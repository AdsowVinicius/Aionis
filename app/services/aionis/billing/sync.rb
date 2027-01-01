# frozen_string_literal: true

module Aionis
  module Billing
    # Única porta que libera acesso. Nunca confia no que chega na notificação ou
    # na URL de retorno: usa só o id e pergunta ao Mercado Pago.
    class Sync
      # Mercado Pago fora do ar no meio de uma notificação: a tarefa repete.
      Unavailable = Class.new(StandardError)

      class << self
        # Dentro do bloco, falha passageira vira Unavailable em vez de ser ignorada.
        # Fora dele (botão "Atualizar", rotina do timer) nada muda.
        def raising_when_unavailable
          previous = ActiveSupport::IsolatedExecutionState[:billing_raise]
          ActiveSupport::IsolatedExecutionState[:billing_raise] = true
          yield
        ensure
          ActiveSupport::IsolatedExecutionState[:billing_raise] = previous
        end

        def subscription(preapproval_id)
          data = fetch(:fetch_subscription, preapproval_id) or return
          checkout = BillingCheckout.find_by_reference(data["external_reference"])
          return unless checkout && checkout.provider_id == data["id"].to_s && checkout.payment_method == "card"

          case data["status"]
          when "authorized"
            activate_card(checkout, data)
            recurring_payments(checkout.subscription.reload, data["id"])
          when "cancelled" then cancelled_at_provider(checkout, data["id"].to_s)
          when "paused"
            sub = checkout.subscription
            sub.update!(status: "past_due") if sub.mp_preapproval_id == data["id"].to_s
          end
        end

        def authorized_payment(id)
          data = fetch(:fetch_authorized_payment, id) or return
          sub = Subscription.find_by(mp_preapproval_id: data["preapproval_id"].to_s)
          unless sub
            subscription(data["preapproval_id"])
            sub = Subscription.find_by(mp_preapproval_id: data["preapproval_id"].to_s)
          end
          apply_authorized(sub, data) if sub
        end

        def payment(id)
          data = fetch(:fetch_payment, id) or return
          apply_payment(data)
        end

        # Confere o que ainda está em aberto (botão "Atualizar" e rotina diária).
        def pending(workspace = nil)
          scope = BillingCheckout.pending.where(created_at: 7.days.ago..)
          scope = scope.where(workspace: workspace) if workspace
          scope.find_each do |checkout|
            if checkout.payment_method == "card"
              subscription(checkout.provider_id) if checkout.provider_id
            else
              result = Aionis::Integrations.payments.search_payments(checkout.reference)
              Array(result.data["results"]).each { |data| apply_payment(data) } if result.success?
            end
          end
        end

        def all
          return unless Billing.enabled?

          pending
          close_stale
          Subscription.where(billing_method: "card", status: %w[active past_due]).where.not(mp_preapproval_id: nil).find_each do |sub|
            subscription(sub.mp_preapproval_id)
            end_founder_price(sub.reload)
          end
        end

        # Assinatura trocada, devolvida ou cancelada não pode seguir cobrando.
        # Só é dada como encerrada quando o Mercado Pago confirma; senão repete.
        def close_stale(subscription = nil)
          scope = BillingCheckout.approved.where(payment_method: "card")
          scope = scope.where(subscription: subscription) if subscription
          scope.find_each do |checkout|
            sub = checkout.subscription.reload
            next if sub.mp_preapproval_id == checkout.provider_id && !sub.canceled?

            data = fetch(:fetch_subscription, checkout.provider_id) or next
            stopped = data["status"] == "cancelled" ||
                      Aionis::Integrations.payments.update_subscription(checkout.provider_id, status: "cancelled").success?
            checkout.closed! if stopped
          end
        end

        private

        def fetch(method, id)
          return if id.blank?

          result = Aionis::Integrations.payments.public_send(method, id.to_s)
          return result.data if result.success?

          raise Unavailable, result.message if result.pending? && ActiveSupport::IsolatedExecutionState[:billing_raise]
        end

        def activate_card(checkout, data)
          sub = checkout.subscription
          sub.with_lock do
            next unless checkout.reload.pending?

            sub.settle_plan
            # Só o teste ou o que já foi pago dá acesso antes da primeira cobrança.
            # Sem isso a data não anda: quem libera é o pagamento aprovado.
            free = Billing.free_until(sub, checkout.plan)
            # A data da cortesia não passa para o plano comprado: senão ele sairia de graça.
            ends_at = free&.future? ? free : ((sub.ends_at unless sub.courtesy?) || Time.current)
            if sub.paid_period? && checkout.plan.monthly_price_cents < sub.plan.monthly_price_cents
              sub.assign_attributes(next_plan: checkout.plan, next_plan_at: sub.next_plan_at || sub.ends_at)
            else
              sub.assign_attributes(plan: checkout.plan, next_plan: nil, next_plan_at: nil)
            end
            sub.assign_attributes(price_cents: checkout.amount_cents, billing_method: "card",
                                  mp_preapproval_id: data["id"].to_s, status: "active", canceled_at: nil,
                                  ends_at: ends_at)
            sub.save!
            checkout.approved!
            audit(sub, "Assinatura no cartão autorizada: #{checkout.plan.name}")
          end
          close_stale(sub)
        end

        def recurring_payments(sub, preapproval_id)
          result = Aionis::Integrations.payments.search_authorized_payments(preapproval_id.to_s)
          Array(result.data["results"]).each { |data| apply_authorized(sub, data) } if result.success?
        end

        def apply_authorized(sub, data)
          return unless sub.mp_preapproval_id == data["preapproval_id"].to_s

          paid = data["payment"] || {}
          case paid["status"]
          when "approved"
            apply_recurring(sub, paid["id"], cents(data["transaction_amount"]), parse_time(data["debit_date"]))
          when "rejected"
            sub.update!(status: "past_due") if sub.active?
          end
        end

        def apply_payment(data)
          checkout = BillingCheckout.find_by_reference(data["external_reference"])
          return unless checkout

          sub = checkout.subscription
          amount = cents(data["transaction_amount"])

          case data["status"]
          when "approved"
            return unless data["currency_id"] == "BRL"

            paid_at = parse_time(data["date_approved"]) || Time.current
            if checkout.payment_method == "pix"
              apply_pix(checkout, data["id"], paid_at) if amount >= checkout.amount_cents
            elsif sub.mp_preapproval_id == checkout.provider_id && amount >= [ checkout.amount_cents, sub.price_cents.to_i ].min
              apply_recurring(sub, data["id"], amount, paid_at)
            end
          when "refunded", "charged_back"
            refund(data["id"])
          end
        end

        def apply_recurring(sub, payment_id, amount, paid_at)
          return if payment_id.blank?

          paid_at ||= Time.current
          sub.with_lock do
            next if BillingPayment.exists?(mp_payment_id: payment_id.to_s)

            sub.settle_plan(paid_at + 1.day)
            sub.assign_attributes(status: "active", ends_at: [ sub.ends_at, paid_at ].compact.max + 1.month)
            mark_founder(sub, sub.price_cents, sub.next_plan || sub.plan, paid_at)
            sub.save!
            record(sub, sub.plan, payment_id, amount, paid_at)
          end
        end

        def apply_pix(checkout, payment_id, paid_at)
          sub = checkout.subscription
          sub.with_lock do
            next if BillingPayment.exists?(mp_payment_id: payment_id.to_s)

            plan = checkout.plan
            sub.settle_plan(paid_at)
            if sub.paid_period? && plan.monthly_price_cents < sub.plan.monthly_price_cents
              # Plano menor: começa quando acabar o que já foi pago.
              base = sub.ends_at
              sub.assign_attributes(next_plan: plan, next_plan_at: sub.next_plan_at || base)
            else
              # Vale agora; o que já foi pago (ou o teste) conta antes do novo mês.
              base = [ Billing.free_until(sub, plan, paid_at), paid_at ].compact.max
              sub.assign_attributes(plan: plan, next_plan: nil, next_plan_at: nil)
            end
            sub.assign_attributes(billing_method: "pix", mp_preapproval_id: nil, price_cents: checkout.amount_cents,
                                  status: "active", canceled_at: nil, ends_at: base + 1.month)
            mark_founder(sub, checkout.amount_cents, plan, base)
            sub.save!
            checkout.approved!
            record(sub, plan, payment_id, checkout.amount_cents, paid_at)
          end
          close_stale(sub)
        end

        # Devolução (arrependimento ou contestação): o período pago some.
        def refund(payment_id)
          payment = BillingPayment.find_by(mp_payment_id: payment_id.to_s)
          return unless payment&.approved?

          sub = payment.subscription
          sub.with_lock do
            next unless payment.reload.approved?

            payment.refunded!
            if sub.next_plan && sub.next_plan_at && payment.plan == sub.plan
              sub.next_plan_at = [ sub.next_plan_at - 1.month, Time.current ].max
              sub.settle_plan
            end
            sub.ends_at = [ sub.ends_at - 1.month, Time.current ].max
            sub.status = "canceled"
            sub.canceled_at = Time.current
            sub.save!
            audit(sub, "Pagamento devolvido: assinatura encerrada")
          end
          close_stale(sub)
        end

        def cancelled_at_provider(checkout, preapproval_id)
          sub = checkout.subscription
          if sub.mp_preapproval_id == preapproval_id
            sub.update!(status: "canceled", canceled_at: sub.canceled_at || Time.current) unless sub.canceled?
          elsif checkout.pending?
            checkout.failed!
          end
        end

        # Fim dos 12 meses de fundador no cartão: a próxima cobrança já é cheia.
        def end_founder_price(sub)
          return unless sub.card? && sub.founder_until && sub.ends_at && sub.ends_at >= sub.founder_until - 1.day

          full = (sub.next_plan || sub.plan).monthly_price_cents
          return if sub.price_cents.to_i >= full

          result = Aionis::Integrations.payments.update_subscription(
            sub.mp_preapproval_id, auto_recurring: { transaction_amount: (full / 100.0).round(2), currency_id: "BRL" }
          )
          sub.update!(price_cents: full) if result.success?
        end

        # A vaga de fundador só é gasta quando o dinheiro entra.
        def mark_founder(sub, amount, plan, from)
          return if sub.founder_until || amount != plan.founder_price_cents

          sub.founder_until = from + Billing.config["founder_months"].months
        end

        def record(sub, plan, payment_id, amount, paid_at)
          BillingPayment.create!(workspace: sub.workspace, subscription: sub, plan: plan, mp_payment_id: payment_id.to_s,
                                 amount_cents: amount, status: "approved", paid_at: paid_at)
          audit(sub, "Pagamento da assinatura confirmado")
        end

        def audit(sub, reason)
          AuditLog.log(action: "integration", origin: "integration", workspace: sub.workspace,
                       provider: "mercado_pago", reason: reason, metadata: { subscription_id: sub.id })
        end

        def cents(value) = (value.to_d * 100).round
        def parse_time(value) = value.present? ? Time.zone.parse(value.to_s) : nil
      end
    end
  end
end
