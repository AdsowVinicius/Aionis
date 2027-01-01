# frozen_string_literal: true

module Aionis
  module Whatsapp
    # Cria a mensagem de resposta (OutgoingMessage) e enfileira o envio. Único
    # ponto de composição de respostas — reutilizado por InboundProcessor,
    # DownloadMediaJob e AutoConfirmJob (DRY). Auditado.
    class Responder
      BLOCKED_PREFIX = "⚠️ Sua leitura automática está pausada".freeze

      def self.reply(incoming:, kind:, transaction: nil) = new(incoming).reply(kind, transaction)

      # Resposta com corpo livre (usada pelo Agente Financeiro) — mesmo caminho
      # de OutgoingMessage + SendMessageJob + auditoria das respostas fixas.
      def self.reply_custom(incoming:, body:) = new(incoming).deliver(body, kind: :agent)

      def initialize(incoming)
        @incoming = incoming
        @channel  = incoming.workspace_channel
      end

      def reply(kind, transaction = nil)
        deliver(body(kind, transaction), kind: kind, transaction: transaction)
      end

      def deliver(text, kind:, transaction: nil)
        outgoing = @channel.outgoing_messages.create!(
          workspace:        @channel.workspace,
          incoming_message: @incoming,
          to_number:        @incoming.from_number,
          message_type:     "text",
          body:             text,
          status:           "pending"
        )
        Aionis::Whatsapp::SendMessageJob.perform_later(outgoing.id)

        AuditLog.log(
          action: "integration", origin: "integration",
          workspace: @channel.workspace, provider: @channel.provider,
          financial_transaction: transaction,
          reason: "Resposta enfileirada (#{kind})",
          metadata: { outgoing_message_id: outgoing.id, kind: kind }
        )
        outgoing
      end

      private

      def body(kind, tx)
        case kind
        when :confirmed
          "✅ Lançamento registrado: #{tx.description} — #{brl(tx.amount_cents)}" \
            "#{" · #{tx.category.name}" if tx.category}" \
            "#{" · #{tx.income? ? 'a receber' : 'a pagar'} em #{tx.due_on.strftime('%d/%m')}" if tx.settlement_open?}. (confiança alta)"
        when :review
          "📄 Recebi seu comprovante e criei um lançamento de #{brl(tx.amount_cents)} " \
            "pendente de confirmação. Confira no app."
        when :low_confidence
          "😕 Não consegui ler o comprovante com segurança. Pode reenviar uma foto mais nítida?"
        when :unsupported
          "Recebi seu arquivo, mas só consigo ler foto (JPG/PNG) ou PDF de comprovantes."
        when :cant_read
          "Não consegui baixar seu arquivo. Pode reenviar, por favor?"
        when :blocked
          "#{BLOCKED_PREFIX}: o teste terminou ou o limite do plano foi atingido. " \
            "Seus dados continuam salvos. Veja \"Plano e pagamento\" em https://aionisfinance.com.br"
        when :trial_used
          "#{BLOCKED_PREFIX}: este número já usou o teste grátis em outra conta. " \
            "Escolha um plano em https://aionisfinance.com.br para usar o WhatsApp."
        when :audio_unsupported
          "Recebi seu áudio! Por enquanto só processo comprovantes em foto (JPG/PNG) ou PDF."
        when :number_verified
          "✅ Número confirmado. Suas mensagens agora entram em #{@channel.workspace.name}. " \
            "Se não foi você quem pediu, remova o número na tela WhatsApp do Aionis ou fale com o suporte."
        when :number_taken
          "Este número já está confirmado em outra empresa no Aionis. Remova-o lá antes de confirmar aqui."
        when :code_invalid
          "Código inválido ou vencido. Gere um novo na tela WhatsApp do Aionis."
        else # :help
          "Olá! Envie a foto ou o PDF do seu comprovante que eu registro pra você. 📎"
        end
      end

      def brl(cents)
        format("R$ %.2f", cents.to_i / 100.0).sub(".", ",")
      end
    end
  end
end
