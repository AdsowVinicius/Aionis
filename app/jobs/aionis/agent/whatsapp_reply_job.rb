# frozen_string_literal: true

module Aionis
  module Agent
    # Roda o Agente Financeiro para uma mensagem de TEXTO do WhatsApp — fora da
    # requisição web (loop de tool calling é lento). A resposta sai pelo mesmo
    # caminho das demais (Responder -> SendMessageJob), respeitando o dry-run.
    # Mídia NUNCA passa por aqui: segue no pipeline de OCR (DownloadMediaJob).
    class WhatsappReplyJob < ApplicationJob
      queue_as :default

      INTERRUPTED_REPLY =
        "Não consegui terminar de responder sua última mensagem. Se era um lançamento, " \
        "confira no app antes de enviar de novo."

      def perform(incoming_id)
        incoming = IncomingMessage.find_by(id: incoming_id)
        return unless incoming
        # O agente pode registrar lançamento: roda no máximo uma vez por mensagem,
        # mesmo que a fila repita a tarefa depois de um reinício.
        return warn_interrupted(incoming) unless claim(incoming)

        reply = Conversation.call(
          workspace: incoming.workspace,
          message:   incoming.text.to_s,
          channel:   "whatsapp"
        )

        Aionis::Whatsapp::Responder.reply_custom(incoming: incoming, body: reply.text)
      rescue => e
        Rails.logger.error("[Agent::WhatsappReplyJob] #{e.class}: #{e.message}")
        Aionis::Whatsapp::Responder.reply(incoming: incoming, kind: :help) if incoming
      end

      private

      def claim(incoming)
        IncomingMessage.where(id: incoming.id, status: "received")
                       .update_all(status: "processed", updated_at: Time.current) == 1
      end

      def warn_interrupted(incoming)
        return unless incoming.processed?
        return if OutgoingMessage.exists?(incoming_message_id: incoming.id)

        Aionis::Whatsapp::Responder.reply_custom(incoming: incoming, body: INTERRUPTED_REPLY)
      end
    end
  end
end
