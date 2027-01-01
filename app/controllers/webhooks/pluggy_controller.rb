module Webhooks
  # Avisos da Pluggy. Fino: confere a autenticação, registra o evento (uma vez
  # só), enfileira e responde rápido. O conteúdo não é confiado — o job consulta
  # a Pluggy pelo id.
  class PluggyController < ActionController::Base
    skip_forgery_protection

    MAX_BODY = 1.megabyte

    def receive
      return head :content_too_large if request.content_length.to_i > MAX_BODY

      provider = Aionis::Integrations.open_finance
      raw = request.raw_post
      return head :unauthorized unless provider.valid_webhook?(headers: request.headers, raw_body: raw)

      payload = parse(raw)
      return head :bad_request unless payload.is_a?(Hash)

      notice = provider.parse_webhook(payload)
      return head :ok unless notice

      event = OpenFinanceEvent.register(provider: provider.provider_key, event_id: notice["event_id"],
                                        kind: notice["kind"], payload: notice["data"])
      Aionis::OpenFinance::WebhookJob.perform_later(event.id) unless event.processed?
      head :ok
    end

    private

    def parse(raw)
      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end
  end
end
