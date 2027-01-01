# frozen_string_literal: true

module Aionis
  module Analytics
    # Comentário da IA sobre o que a pessoa está vendo. Só vão para o provedor
    # números e nomes de categoria: nada de nomes de clientes ou fornecedores,
    # descrições de lançamentos ou CPF/CNPJ (LGPD).
    class AiReview
      Result = Struct.new(:ok, :text, :message, keyword_init: true)

      CACHE_TTL = 12.hours
      SYSTEM = <<~TXT
        Você é o analista financeiro do Aionis, para MEI, pequenas empresas e pessoas físicas no Brasil.
        Escreva em português simples e direto, sem jargão. Use apenas os números enviados: não invente
        valores, datas nem nomes. Não recomende investimento específico.
        Responda com uma frase de diagnóstico e até 3 ações práticas, cada uma numa linha começando com "- ".
        No máximo 90 palavras. Não use outra formatação.
      TXT

      # A análise usa a Anthropic: sem a chave dela, o botão não aparece.
      def self.available?
        ai = Aionis::Integrations.ai
        ai.configured? && ai.provider_key == "anthropic"
      end

      def initialize(workspace, subject:, numbers:)
        @workspace = workspace
        @subject = subject
        @numbers = numbers.compact_blank
      end

      def call
        return failed("A análise por IA ainda não está ligada.") unless self.class.available?
        return failed("Ainda não há números suficientes para analisar.") if @numbers.empty?

        # Mesmos números no mesmo dia não gastam outra mensagem.
        cached = Rails.cache.read(cache_key)
        return Result.new(ok: true, text: cached) if cached

        unless Aionis::Billing::Access.new(@workspace).allows?(:messages)
          return failed("As mensagens de IA do seu plano acabaram neste mês.")
        end

        answer = Aionis::Integrations.ai.chat(messages: [ { role: "user", content: prompt } ], system: SYSTEM, max_tokens: 500)
        text = text_of(answer)
        if text.blank?
          Rails.logger.warn("[AiReview] sem resposta: #{answer.message.to_s.truncate(200)}")
          return failed("A IA não respondeu agora. A análise acima continua valendo.")
        end

        BillingUsageEvent.record!(@workspace.id, :messages)
        record(answer, text)
        Rails.cache.write(cache_key, text, expires_in: CACHE_TTL)
        Result.new(ok: true, text: text)
      end

      private

      def prompt
        lines = @numbers.map { |key, value| "- #{key.to_s.tr('_', ' ')}: #{value}" }.join("\n")
        "Tipo de espaço: #{@workspace.kind.upcase}\nAssunto: #{@subject}\nNúmeros:\n#{lines}"
      end

      def text_of(answer)
        return "" unless answer.success?

        Array(answer.data["content"]).select { |block| block["type"] == "text" }.map { |block| block["text"] }.join("\n").strip
      end

      def cache_key
        [ "ai-review", @workspace.id, Date.current.iso8601, Digest::SHA256.hexdigest(prompt) ]
      end

      # Registro de custo; uma falha aqui não pode esconder a resposta.
      def record(answer, text)
        usage = answer.data["usage"] || {}
        AiInteraction.create!(
          workspace: @workspace, kind: "completion", provider: answer.provider, model: usage["model"] || answer.data["model"],
          prompt: prompt, response: text, tokens_input: usage["input_tokens"].to_i, tokens_output: usage["output_tokens"].to_i,
          cost_cents: usage["cost_cents"].to_f, duration_ms: usage["duration_ms"]
        )
      rescue => e
        Rails.logger.error("[AiReview] falha ao registrar: #{e.message}")
      end

      def failed(message) = Result.new(ok: false, message: message)
    end
  end
end
