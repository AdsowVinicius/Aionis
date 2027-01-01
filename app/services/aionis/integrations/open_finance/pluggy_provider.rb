# frozen_string_literal: true

require "json"
require "uri"
require "net/http"
require "openssl"
require "bigdecimal"

module Aionis
  module Integrations
    module OpenFinance
      # Provedor de Open Finance via Pluggy (https://docs.pluggy.ai).
      #
      # Traduz o contrato OpenFinance::Base para a API da Pluggy. Credenciais só
      # via ENV (config/aionis/integrations.yml). Cliente HTTP injetável nos testes.
      # Mapeamento: consent_id == itemId da Pluggy.
      class PluggyProvider < Base
        HttpResponse = Struct.new(:code, :body)

        API_KEY_TTL       = 110.minutes # a chave da Pluggy vale 2 horas
        SIGNATURE_MAX_AGE = 5.minutes
        MAX_PAGES         = 40
        ID_FORMAT         = /\A[0-9a-zA-Z-]{1,64}\z/
        BRAZIL            = "America/Sao_Paulo"

        CONNECTION_EVENTS = %w[item/created item/updated item/error item/login_succeeded
                               item/waiting_user_input item/waiting_user_action].freeze
        WAITING_CODES = %w[INVALID_CREDENTIALS_MFA USER_INPUT_TIMEOUT USER_AUTHORIZATION_PENDING
                           ACCOUNT_NEEDS_ACTION].freeze

        def configured?
          client_id.present? && client_secret.present?
        end

        # A conexão (item) é criada pelo Pluggy Connect com este token.
        def create_consent(workspace_id:, redirect_url:, connection_id: nil)
          return unavailable("Pluggy não configurado") unless configured?
          return invalid_id if connection_id && !valid_id?(connection_id)

          options = { clientUserId: owner_reference(workspace_id), avoidDuplicates: true }
          options[:oauthRedirectUri] = redirect_url if redirect_url.present?
          body = { options: options }
          body[:itemId] = connection_id if connection_id

          on_ok(request(:post, "connect_token", body: body)) do |json|
            token = json["accessToken"]
            Result.ok(provider: provider_key, data: {
              "connect_token" => token,
              "redirect_url"  => "#{connect_url}?connect_token=#{token}",
              "expires_at"    => nil
            })
          end
        end

        def fetch_connection(consent_id:)
          return unavailable("Pluggy não configurado") unless configured?
          return invalid_id unless valid_id?(consent_id)

          on_ok(request(:get, "items/#{consent_id}")) do |json|
            Result.ok(provider: provider_key, data: normalize_connection(json))
          end
        end

        def fetch_accounts(consent_id:)
          return unavailable("Pluggy não configurado") unless configured?

          accounts = []
          (1..MAX_PAGES).each do |page|
            resp = request(:get, "accounts", query: { itemId: consent_id, page: page })
            return failure(resp) unless ok?(resp)

            json = parse(resp.body)
            accounts.concat(Array(json["results"]))
            break if page >= json["totalPages"].to_i
          end
          Result.ok(provider: provider_key, data: { "accounts" => accounts.map { |a| normalize_account(a) } })
        end

        # Paginação por cursor (GET /v2/transactions; o endpoint antigo foi desativado).
        def fetch_transactions(account_id:, from:, to:)
          return unavailable("Pluggy não configurado") unless configured?

          found = []
          query = { accountId: account_id, dateFrom: from, dateTo: to }
          MAX_PAGES.times do
            resp = request(:get, "v2/transactions", query: query)
            return failure(resp) unless ok?(resp)

            json = parse(resp.body)
            found.concat(Array(json["results"]))
            query = next_page(query, json["next"]) or break
          end
          Result.ok(provider: provider_key,
                    data: { "transactions" => found.filter_map { |t| normalize_transaction(t) } })
        end

        def revoke_consent(consent_id:)
          return unavailable("Pluggy não configurado") unless configured?
          return invalid_id unless valid_id?(consent_id)

          resp = request(:delete, "items/#{consent_id}")
          ok?(resp) || resp.code.to_i == 404 ? Result.ok(provider: provider_key, data: {}) : failure(resp)
        end

        # Cada proteção configurada precisa conferir; sem nenhuma, recusa tudo.
        # - PLUGGY_WEBHOOK_SECRET: cabeçalho fixo cadastrado no painel da Pluggy.
        # - PLUGGY_WEBHOOK_SIGNING_SECRET: assinatura HMAC (X-Pluggy-Signature).
        def valid_webhook?(headers:, raw_body:)
          secret  = settings[:webhook_secret].to_s
          signing = settings[:webhook_signing_secret].to_s
          return false if secret.empty? && signing.empty?

          (secret.empty? || secret_header?(headers, secret)) &&
            (signing.empty? || signed?(headers, raw_body.to_s, signing))
        end

        def parse_webhook(payload)
          name = payload["event"].to_s
          kind =
            case name
            when *CONNECTION_EVENTS then "connection_changed"
            when "item/deleted" then "connection_deleted"
            when "transactions/created", "transactions/updated" then "transactions_changed"
            when "transactions/deleted" then "transactions_deleted"
            end
          event_id = payload["eventId"].to_s
          item_id = payload["itemId"].to_s
          return unless kind && event_id.present? && valid_id?(item_id)

          {
            "event_id" => event_id.first(100),
            "kind"     => kind,
            "data"     => {
              "connection_id"   => item_id,
              "owner_reference" => payload["clientUserId"].to_s.first(100).presence,
              "account_id"      => payload["accountId"].to_s.first(64).presence,
              "transaction_ids" => Array(payload["transactionIds"]).map(&:to_s).presence
            }.compact
          }
        end

        def widget
          {
            script_url: settings[:widget_url].presence || "https://cdn.pluggy.ai/pluggy-connect/latest/pluggy-connect.js",
            include_sandbox: ActiveModel::Type::Boolean.new.cast(settings[:sandbox].presence) || false
          }
        end

        private

        # --- HTTP + auth ---

        def request(method, path, query: {}, body: nil, retried: false)
          key = api_key
          return HttpResponse.new(@auth_status || 401, '{"message":"auth falhou"}') if key.blank?

          headers = { "Content-Type" => "application/json", "X-API-KEY" => key }
          resp = call_http(method, build_url(path, query), headers, body && body.to_json)
          # Chave vencida ou trocada: autentica de novo uma vez.
          if [ 401, 403 ].include?(resp.code.to_i) && !retried
            @api_key = nil
            return request(method, path, query: query, body: body, retried: true)
          end
          resp
        end

        # clientId/secret -> apiKey, guardada enquanto vale.
        def api_key
          return @api_key if @api_key && @api_key_expires_at > Time.current

          resp = call_http(:post, build_url("auth", {}), { "Content-Type" => "application/json" },
                           { clientId: client_id, clientSecret: client_secret }.to_json)
          @auth_status = resp.code.to_i
          @api_key_expires_at = Time.current + API_KEY_TTL
          @api_key = ok?(resp) ? parse(resp.body)["apiKey"] : nil
        end

        def call_http(method, url, headers, body)
          (settings[:http] || method(:net_http)).call(method, url, headers, body)
        rescue SystemCallError, IOError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError => e
          HttpResponse.new(0, e.class.name)
        end

        def net_http(method, url, headers, body)
          uri = URI(url)
          klass = { get: Net::HTTP::Get, post: Net::HTTP::Post, delete: Net::HTTP::Delete }.fetch(method)
          req = klass.new(uri)
          headers.each { |k, v| req[k] = v }
          req.body = body if body
          res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                read_timeout: timeout, open_timeout: timeout) { |h| h.request(req) }
          HttpResponse.new(res.code.to_i, res.body)
        end

        def build_url(path, query)
          url = "#{base_url.chomp('/')}/#{path}"
          query = query.compact
          query.any? ? "#{url}?#{URI.encode_www_form(query)}" : url
        end

        # "next" vem como consulta pronta ("?accountId=...&after=..."); só o cursor importa.
        def next_page(query, following)
          return nil if following.blank?

          after = URI.decode_www_form(following.to_s.sub(/\A[^?]*\?/, "")).to_h["after"] || following.to_s
          after == query[:after] ? nil : query.merge(after: after)
        end

        def on_ok(resp)
          ok?(resp) ? yield(parse(resp.body)) : failure(resp)
        end

        def ok?(resp) = resp && resp.code.to_i.between?(200, 299)

        def failure(resp)
          Result.error(provider: provider_key,
                       message: "Pluggy respondeu #{resp&.code}: #{resp&.body.to_s.truncate(200)}",
                       data: { "http_status" => resp&.code.to_i })
        end

        def invalid_id = Result.error(provider: provider_key, message: "Identificador de conexão inválido")

        def valid_id?(id) = id.to_s.match?(ID_FORMAT)

        def parse(body)
          JSON.parse(body.to_s)
        rescue JSON::ParserError
          {}
        end

        # --- Webhook ---

        def secret_header?(headers, secret)
          given = headers["X-Webhook-Secret"].presence || headers["Authorization"].to_s.delete_prefix("Bearer ")
          secure_equal?(given, secret)
        end

        # X-Pluggy-Signature: t=<segundos>,v1=<HMAC-SHA256 hex de "<t>.<corpo>">
        def signed?(headers, raw_body, signing)
          parts = headers["X-Pluggy-Signature"].to_s.split(",").map { |p| p.strip.split("=", 2) }
          timestamp = parts.find { |k, _| k == "t" }&.last.to_s
          return false unless timestamp.match?(/\A\d+\z/)
          return false if (Time.current.to_i - timestamp.to_i).abs > SIGNATURE_MAX_AGE

          expected = OpenSSL::HMAC.hexdigest("SHA256", signing, "#{timestamp}.#{raw_body}".b)
          parts.any? { |k, v| k == "v1" && secure_equal?(v, expected) }
        end

        # Comparação em tempo constante.
        def secure_equal?(given, expected)
          ActiveSupport::SecurityUtils.secure_compare(given.to_s, expected.to_s)
        end

        # --- Normalização ---

        def normalize_connection(item)
          code = item.dig("error", "code").presence || item["executionStatus"].to_s
          {
            "external_id"     => item["id"],
            "owner_reference" => item["clientUserId"],
            "status"          => connection_status(item["status"].to_s, item["executionStatus"].to_s),
            "error_code"      => %w[SUCCESS CREATED].include?(code) ? nil : code.presence,
            "institution"     => item.dig("connector", "name"),
            "expires_at"      => item["consentExpiresAt"]
          }
        end

        def connection_status(status, execution)
          return "expired" if execution == "USER_AUTHORIZATION_EXPIRED"
          return "consent_revoked" if execution == "USER_AUTHORIZATION_REVOKED"

          case status
          when "LOGIN_ERROR" then "login_error"
          when "WAITING_USER_INPUT", "WAITING_USER_ACTION" then "waiting_user"
          when "UPDATED" then "active"
          when "UPDATING" then "updating"
          else WAITING_CODES.include?(execution) ? "waiting_user" : "error"
          end
        end

        def normalize_account(a)
          # bankData.transferNumber: "<compe>/<agência>/<conta>"
          compe, branch, transfer_number = a.dig("bankData", "transferNumber").to_s.split("/", 3)
          number = transfer_number.presence || a["number"].to_s
          if transfer_number.blank? && (match = number.match(%r{\A(\d{3,5})/(\d[\d.]*-?[\dXx]?)\z}))
            branch, number = match.captures
          end
          {
            "external_id"   => a["id"],
            "name"          => a["name"].presence || a["marketingName"],
            "institution"   => a.dig("bankData", "name"),
            "bank_code"     => transfer_number.present? ? compe : nil,
            "branch"        => branch.presence || a.dig("bankData", "branch"),
            "number"        => number.presence,
            "kind"          => account_kind(a["type"], a["subtype"]),
            "currency"      => a["currencyCode"].presence || "BRL",
            "balance_cents" => to_cents(a["balance"])
          }
        end

        # PENDING (parcela futura, agendamento) ainda não aconteceu: fica de fora.
        def normalize_transaction(t)
          return if t["status"].to_s.upcase == "PENDING"

          foreign = t["currencyCode"].present? && t["currencyCode"] != "BRL"
          cents = to_cents(foreign ? t["amountInAccountCurrency"] : t["amount"])
          return if cents.nil?

          {
            "external_id"  => t["id"],
            "amount_cents" => cents.abs,
            "direction"    => (t["type"].to_s.upcase == "CREDIT" ? "credit" : "debit"),
            "date"         => parse_date(t["date"]),
            "description"  => t["description"].presence || t["descriptionRaw"],
            # Só o necessário: dados de quem pagou ou recebeu não são guardados.
            "raw"          => t.slice("providerId", "category", "status")
          }
        end

        def account_kind(type, subtype)
          case subtype.to_s.upcase
          when "CHECKING_ACCOUNT" then "checking"
          when "SAVINGS_ACCOUNT"  then "savings"
          else type.to_s.upcase == "CREDIT" ? "credit" : "other"
          end
        end

        def to_cents(value)
          return nil if value.nil?
          (BigDecimal(value.to_s) * 100).round.to_i
        rescue ArgumentError
          nil
        end

        # Datas vêm em UTC. Meia-noite em ponto é só a data; com hora, vale o dia no Brasil.
        def parse_date(str)
          return nil if str.blank?

          time = Time.iso8601(str)
          midnight = time.utc.hour.zero? && time.min.zero? && time.sec.zero?
          (midnight ? time.utc : time.in_time_zone(BRAZIL)).to_date.iso8601
        rescue ArgumentError
          begin
            Date.iso8601(str).iso8601
          rescue ArgumentError
            nil
          end
        end

        # --- Settings (ENV via integrations.yml) ---

        def base_url      = settings[:base_url].presence || "https://api.pluggy.ai"
        def connect_url   = settings[:connect_url].presence || "https://connect.pluggy.ai"
        def client_id     = settings[:client_id].to_s
        def client_secret = settings[:client_secret].to_s
        def timeout       = (settings[:timeout].presence || 20).to_i
      end
    end
  end
end
