# frozen_string_literal: true

require "net/http"
require "json"

module Aionis
  module Integrations
    module Payments
      # Mercado Pago: assinaturas (/preapproval) no cartão e pagamento avulso
      # (Checkout Pro) para Pix e boleto. Nenhum dado de cartão passa pelo Aionis:
      # o cliente paga na página do Mercado Pago.
      class MercadoPagoProvider < Base
        API = "https://api.mercadopago.com"
        ID_FORMAT = /\A[\w-]+\z/

        def configured? = settings[:access_token].present?

        def create_subscription(attrs, key: nil) = request(Net::HTTP::Post, "/preapproval", body: attrs, key: key)
        def create_preference(attrs, key: nil)   = request(Net::HTTP::Post, "/checkout/preferences", body: attrs, key: key)
        def update_subscription(id, attrs)       = by_id(Net::HTTP::Put, "/preapproval/", id, body: attrs)
        def fetch_subscription(id)               = by_id(Net::HTTP::Get, "/preapproval/", id)
        def fetch_payment(id)                    = by_id(Net::HTTP::Get, "/v1/payments/", id)
        def fetch_authorized_payment(id)         = by_id(Net::HTTP::Get, "/authorized_payments/", id)

        def search_payments(external_reference)
          return invalid_id unless external_reference.to_s.match?(ID_FORMAT)

          request(Net::HTTP::Get, "/v1/payments/search?external_reference=#{external_reference}")
        end

        def search_authorized_payments(preapproval_id)
          return invalid_id unless preapproval_id.to_s.match?(ID_FORMAT)

          request(Net::HTTP::Get, "/authorized_payments/search?preapproval_id=#{preapproval_id}")
        end

        # Assinatura das notificações, como nos SDKs oficiais do Mercado Pago:
        # HMAC-SHA256 de "id:<data.id>;request-id:<x-request-id>;ts:<ts>;",
        # omitindo as partes ausentes.
        def valid_signature?(signature:, request_id:, data_id:)
          secret = settings[:webhook_secret].to_s
          return false if secret.blank?

          parts = signature.to_s.split(",").filter_map { |p| p.split("=", 2).map(&:strip) if p.include?("=") }.to_h
          ts, v1 = parts.values_at("ts", "v1")
          return false if ts.blank? || v1.blank?

          manifest = +""
          manifest << "id:#{data_id};" if data_id.present?
          manifest << "request-id:#{request_id};" if request_id.present?
          manifest << "ts:#{ts};"
          ActiveSupport::SecurityUtils.secure_compare(OpenSSL::HMAC.hexdigest("SHA256", secret, manifest), v1)
        end

        private

        def by_id(verb, path, id, body: nil)
          return invalid_id unless id.to_s.match?(ID_FORMAT)

          request(verb, "#{path}#{id}", body: body)
        end

        def invalid_id = Result.error(provider: provider_key, message: "Identificador inválido")

        def request(verb, path, body: nil, key: nil)
          return unavailable("Mercado Pago não configurado") unless configured?

          uri = URI("#{API}#{path}")
          req = verb.new(uri)
          req["Authorization"] = "Bearer #{settings[:access_token]}"
          req["Content-Type"] = "application/json"
          req["X-Idempotency-Key"] = key if key
          req.body = body.to_json if body

          timeout = settings.fetch(:timeout, 15).to_i
          response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: timeout, read_timeout: timeout) do |http|
            http.request(req)
          end
          json = JSON.parse(response.body.presence || "{}")
          return Result.ok(provider: provider_key, data: json) if response.is_a?(Net::HTTPSuccess)

          # Só o código e a mensagem do erro: o corpo pode conter e-mail do pagador.
          Rails.logger.warn("[MercadoPago] #{req.method} #{uri.path} -> #{response.code} #{json['message'].to_s.first(120)}")
          message = "Mercado Pago respondeu #{response.code}"
          return Result.pending(provider: provider_key, message: message) if response.code == "429" || response.code.start_with?("5")

          Result.error(provider: provider_key, message: message)
        rescue => e
          Rails.logger.warn("[MercadoPago] #{e.class}: #{e.message.to_s.first(120)}")
          # Rede ou resposta ilegível: passageiro, vale tentar de novo.
          Result.pending(provider: provider_key, message: "Falha ao falar com o Mercado Pago")
        end
      end
    end
  end
end
