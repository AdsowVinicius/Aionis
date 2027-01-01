module Webhooks
  # Notificações do Mercado Pago. Fino: confere a assinatura, enfileira e responde.
  # O conteúdo não é confiado — o job consulta o Mercado Pago pelo id.
  class MercadopagoController < ActionController::Base
    skip_forgery_protection

    def receive
      signed_id = request.query_parameters["data.id"]
      valid = Aionis::Integrations.payments.valid_signature?(
        signature: request.headers["x-signature"],
        request_id: request.headers["x-request-id"],
        data_id: signed_id
      )
      return head :unauthorized unless valid

      data = params[:data]
      id = signed_id.presence || (data.respond_to?(:key?) ? data[:id] : nil)
      type = params[:type].presence || params[:topic]
      Aionis::Billing::NotificationJob.perform_later(type.to_s, id.to_s) if id.present?
      head :ok
    end
  end
end
