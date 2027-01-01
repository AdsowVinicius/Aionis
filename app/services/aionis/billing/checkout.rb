# frozen_string_literal: true

module Aionis
  module Billing
    # Começa uma compra (ou troca de plano). O cliente paga na página do Mercado
    # Pago: nenhum dado de cartão passa pelo Aionis. Nada é liberado aqui — só
    # quando o Mercado Pago confirma (Sync).
    class Checkout
      Outcome = Struct.new(:url, :notice, :error, keyword_init: true)

      def self.call(**args) = new(**args).call

      def initialize(workspace:, plan:, method:, payer_email:, return_url:, notification_url:)
        @workspace, @plan, @method = workspace, plan, method.to_s
        @payer_email = payer_email.to_s.strip
        @return_url, @notification_url = return_url, notification_url
      end

      def call
        return fail_with("O pagamento online ainda não está ativo.") unless Billing.enabled?
        return fail_with("Este plano não está à venda.") unless @plan && Plan.for_sale.include?(@plan)
        return fail_with("Este plano não serve para este tipo de espaço.") unless @plan.available_to?(@workspace.kind)
        return fail_with("Escolha a forma de pagamento.") unless BillingCheckout::METHODS.include?(@method)
        return fail_with("Informe um e-mail válido.") unless @payer_email.match?(URI::MailTo::EMAIL_REGEXP)

        @subscription = Trial.ensure!(@workspace).reload
        @subscription.settle_plan
        @subscription.save! if @subscription.changed?
        @amount = (Billing.test_price_for(@workspace) if @method == "pix") || Billing.price_for(@subscription, @plan)

        # Assinatura cancelada não se altera no Mercado Pago: nesse caso é nova compra.
        if @method == "card" && @subscription.card? && (@subscription.active? || @subscription.past_due?) && @subscription.access?
          return fail_with("Você já assina este plano.") if @subscription.effective_plan == @plan && @subscription.next_plan.nil?
          return change_in_place if @amount <= @subscription.price_cents.to_i
        end

        start_checkout
      end

      private

      # Plano igual ou menor: só muda o valor da assinatura existente. O plano
      # menor passa a valer no fim do período já pago.
      def change_in_place
        result = provider.update_subscription(@subscription.mp_preapproval_id,
                                              auto_recurring: { transaction_amount: reais, currency_id: "BRL" })
        return fail_with("Não foi possível trocar o plano agora. Tente de novo.") unless result.success?

        if @subscription.paid_period? && @plan.monthly_price_cents < @subscription.plan.monthly_price_cents
          starts = @subscription.next_plan_at || @subscription.ends_at
          @subscription.update!(next_plan: @plan, next_plan_at: starts, price_cents: @amount)
          Outcome.new(notice: "Plano alterado. O #{@plan.name} começa em #{I18n.l(starts.to_date)}.")
        else
          # Desfazer a troca converte o tempo já pago no plano menor.
          ends_at = @subscription.paid_period? ? Billing.free_until(@subscription, @plan) : @subscription.ends_at
          @subscription.update!(plan: @plan, next_plan: nil, next_plan_at: nil, price_cents: @amount, ends_at: ends_at)
          Outcome.new(notice: "Plano alterado para #{@plan.name}.")
        end
      end

      def start_checkout
        checkout = BillingCheckout.create!(workspace: @workspace, subscription: @subscription, plan: @plan,
                                           payment_method: @method, amount_cents: @amount)
        result = @method == "card" ? create_subscription(checkout) : create_preference(checkout)
        url = result.data["init_point"]

        if result.success? && url.to_s.start_with?("https://")
          checkout.update!(provider_id: result.data["id"].to_s)
          Outcome.new(url: url)
        else
          checkout.failed!
          fail_with("Não foi possível abrir o pagamento. Tente de novo em alguns minutos.")
        end
      end

      def create_subscription(checkout)
        recurring = { frequency: 1, frequency_type: "months", transaction_amount: reais, currency_id: "BRL" }
        # Não cobra antes de acabar o teste ou o que já foi pago.
        free_until = Billing.free_until(@subscription, @plan)
        recurring[:start_date] = free_until.utc.iso8601(3) if free_until && free_until > 1.hour.from_now

        provider.create_subscription({
          reason: @plan.name, external_reference: checkout.reference, payer_email: @payer_email,
          back_url: @return_url, status: "pending", auto_recurring: recurring
        }, key: idempotency_key(checkout))
      end

      def create_preference(checkout)
        provider.create_preference({
          items: [ { id: @plan.slug, title: "#{@plan.name} — 1 mês", quantity: 1, unit_price: reais, currency_id: "BRL" } ],
          payer: { email: @payer_email },
          external_reference: checkout.reference,
          back_urls: { success: @return_url, pending: @return_url, failure: @return_url },
          auto_return: "approved",
          notification_url: @notification_url
        }, key: idempotency_key(checkout))
      end

      def idempotency_key(checkout) = "#{checkout.reference}-#{checkout.created_at.to_i}"
      def reais = (@amount / 100.0).round(2)
      def provider = Aionis::Integrations.payments
      def fail_with(message) = Outcome.new(error: message)
    end
  end
end
