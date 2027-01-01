# frozen_string_literal: true

require "json"
require "uri"
require "net/http"

module Aionis
  module Integrations
    module Ai
      # Provedor de IA via Anthropic Claude (Messages API).
      #
      # Usado como fallback do motor de classificação (CLAUDE.md §4: "IA barata
      # para revisar/classificar") e como cérebro do Agente Financeiro (chat com
      # tool calling). O restante do app não conhece a Anthropic — fala só com
      # Aionis::Integrations.ai. Cliente HTTP injetável (settings[:http]).
      #
      # Ativação: AI_PROVIDER=anthropic + AI_API_KEY (nenhuma credencial fixa).
      class AnthropicProvider < Base
        ENDPOINT      = "https://api.anthropic.com/v1/messages"
        API_VERSION   = "2023-06-01"
        DEFAULT_MODEL = "claude-haiku-4-5"

        def configured?
          api_key.present?
        end

        def health
          return unavailable("IA não configurada") unless configured?

          resp = post_raw(model: agent_model, max_tokens: 1, messages: [ { role: "user", content: "ok" } ])
          ok?(resp) ? Result.ok(provider: provider_key, data: {}) : failure(resp)
        end

        def classify(context:)
          return unavailable("IA não configurada") unless configured?

          prompt   = build_prompt(context)
          started  = monotonic
          response = post(system: PERSONA, user: prompt)
          elapsed  = ((monotonic - started) * 1000).round

          build_result(response, prompt, elapsed)
        rescue => e
          Result.error(provider: provider_key, message: "Falha na IA: #{e.message}")
        end

        def review(context:)   = classify(context: context)

        # Conversa com tool calling (Agente Financeiro). Devolve os blocos crus
        # (text/tool_use) — quem executa tools é o orquestrador, nunca o provider.
        def chat(messages:, system: nil, tools: [], model: nil, max_tokens: nil)
          return unavailable("IA não configurada") unless configured?

          body = {
            model:      model.presence || agent_model,
            max_tokens: (max_tokens || agent_max_tokens).to_i,
            messages:   messages
          }
          body[:system] = system if system.present?
          body[:tools]  = tools if tools.present?

          started  = monotonic
          response = post_raw(body)
          elapsed  = ((monotonic - started) * 1000).round
          return failure(response) unless ok?(response)

          json = parse(response.body)
          Result.ok(provider: provider_key, data: {
            "content"     => Array(json["content"]),
            "stop_reason" => json["stop_reason"],
            "model"       => json["model"] || body[:model],
            "usage"       => usage_of(json, elapsed)
          })
        rescue => e
          Result.error(provider: provider_key, message: "Falha na IA: #{e.message}")
        end

        def complete(prompt:, **_options)
          return unavailable("IA não configurada") unless configured?

          started  = monotonic
          response = post(system: nil, user: prompt.to_s)
          elapsed  = ((monotonic - started) * 1000).round
          json     = parse(response.body)
          Result.ok(provider: provider_key, data: {
            "text"     => text_of(json),
            "usage"    => usage_of(json, elapsed)
          })
        end

        private

        def build_result(response, prompt, elapsed_ms)
          return failure(response) unless ok?(response)

          json    = parse(response.body)
          content = text_of(json)
          parsed  = extract_json(content)

          Result.ok(provider: provider_key, data: {
            "category_id" => parsed["category_id"],
            "confidence"  => parsed["confidence"].to_i.clamp(0, 100),
            "reasons"     => Array(parsed["reasons"]).map(&:to_s),
            "prompt"      => prompt,
            "response"    => content,
            "model"       => json["model"] || model,
            "usage"       => usage_of(json, elapsed_ms)
          })
        end

        # --- HTTP ---

        def post(system:, user:)
          body = {
            model:      model,
            max_tokens: max_tokens,
            messages:   [{ role: "user", content: user }]
          }
          body[:system] = system if system.present?
          post_raw(body)
        end

        def post_raw(body)
          headers = {
            "content-type"      => "application/json",
            "x-api-key"         => api_key,
            "anthropic-version" => API_VERSION
          }
          http.call(:post, ENDPOINT, headers, tuned(body).to_json)
        end

        # O Haiku 5.5 "pensa" por padrão, e isso gasta o limite de saída. As
        # respostas daqui são curtas: fica desligado, como no Haiku 4.5.
        def tuned(body)
          body[:model].to_s.start_with?("claude-haiku-5") ? body.merge(thinking: { type: "disabled" }) : body
        end

        def failure(resp)
          Result.error(provider: provider_key,
                       message: "Anthropic respondeu #{resp&.code}: #{resp&.body.to_s.truncate(200)}")
        end

        # --- Parsing ---

        def text_of(json)
          Array(json["content"]).find { |b| b["type"] == "text" }&.dig("text").to_s
        end

        def usage_of(json, elapsed_ms)
          usage = json["usage"] || {}
          input  = usage["input_tokens"].to_i
          output = usage["output_tokens"].to_i
          {
            "input_tokens"  => input,
            "output_tokens" => output,
            "cost_cents"    => cost_cents(input, output),
            "duration_ms"   => elapsed_ms,
            "model"         => json["model"] || model
          }
        end

        # --- Settings (ENV via integrations.yml) ---

        def api_key    = settings[:api_key].to_s
        def model      = settings[:model].presence || DEFAULT_MODEL
        def max_tokens = settings.fetch(:max_tokens, 400).to_i
        # Agente conversacional: modelo próprio (Haiku barato por padrão;
        # AGENT_MODEL pode subir para Sonnet) e teto maior de tokens de saída.
        def agent_model      = settings[:agent_model].presence || model
        def agent_max_tokens = settings.fetch(:agent_max_tokens, 1024).to_i
        # Preços US$/1M tokens para estimar custo (quando ENV não define):
        # Haiku 5.5, até 100 mil tokens de entrada, e Haiku 4.5.
        def default_input_price  = model.start_with?("claude-haiku-5") ? 0.10 : 1.0
        def default_output_price = model.start_with?("claude-haiku-5") ? 0.50 : 5.0
      end
    end
  end
end
