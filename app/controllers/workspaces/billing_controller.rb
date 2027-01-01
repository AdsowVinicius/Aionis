module Workspaces
  # Plano e pagamento dentro da conta. Controller fino: as regras estão em
  # Aionis::Billing. Só o dono do workspace mexe em cobrança.
  class BillingController < Workspaces::BaseController
    before_action :require_owner!

    def show
      sync_return
      @enabled      = Aionis::Billing.enabled?
      @access       = Aionis::Billing::Access.new(current_workspace)
      @subscription = @access.subscription
      @plans, @other_plans = Plan.for_sale.to_a.select { |p| p.available_to?(current_workspace.kind) }
                                 .partition { |p| p.segment.blank? || p.segment == current_workspace.kind }
      @payments     = current_workspace.billing_payments.includes(:plan).order(paid_at: :desc).limit(12)
      @chosen       = params[:plan]
    end

    def checkout
      unless params[:accept_terms] == "1"
        return redirect_to workspace_billing_path(current_workspace, plan: params[:plan]),
                           alert: "Para assinar, aceite os Termos de Uso."
      end

      current_user.update_columns(terms_accepted_at: Time.current, terms_version: Aionis::Legal.terms_version)
      outcome = Aionis::Billing::Checkout.call(
        workspace: current_workspace,
        plan: Plan.find_by(slug: params[:plan]),
        method: params[:method_kind],
        payer_email: params[:payer_email],
        return_url: workspace_billing_url(current_workspace),
        notification_url: mercadopago_webhook_url
      )

      if outcome.url
        redirect_to outcome.url, allow_other_host: true
      else
        redirect_to workspace_billing_path(current_workspace), notice: outcome.notice, alert: outcome.error
      end
    end

    def refresh
      Aionis::Billing::Sync.pending(current_workspace)
      sub = current_workspace.subscription
      Aionis::Billing::Sync.subscription(sub.mp_preapproval_id) if sub&.card?
      redirect_to workspace_billing_path(current_workspace), notice: "Situação conferida no Mercado Pago."
    end

    def cancel
      sub = current_workspace.subscription
      if sub && (sub.active? || sub.past_due?) && Aionis::Billing::Cancellation.call(sub)
        redirect_to workspace_billing_path(current_workspace),
                    notice: "Assinatura cancelada. Você continua com acesso até o fim do período pago."
      else
        redirect_to workspace_billing_path(current_workspace),
                    alert: "Não foi possível cancelar agora. Tente de novo ou escreva para o suporte."
      end
    end

    private

    def require_owner!
      return if current_workspace.owner_id == current_user.id

      redirect_to workspace_dashboard_path(current_workspace), alert: "Só o dono do workspace cuida do plano."
    end

    # Volta do Mercado Pago: os ids da URL só dizem o que consultar.
    def sync_return
      return unless Aionis::Billing.enabled?

      Aionis::Billing::Sync.subscription(params[:preapproval_id]) if params[:preapproval_id].present?
      Aionis::Billing::Sync.payment(params[:payment_id]) if params[:payment_id].to_s.match?(/\A\d+\z/)
    end
  end
end
