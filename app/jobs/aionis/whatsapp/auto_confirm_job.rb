# frozen_string_literal: true

module Aionis
  module Whatsapp
    # Último passo do pipeline WhatsApp: após o ProcessDocumentJob extrair e
    # classificar o documento, cria a FinancialTransaction conforme a confiança
    # e responde ao usuário. Disparado pelo ProcessDocumentJob para documentos
    # com source "whatsapp". A construção do lançamento fica no service
    # compartilhado Aionis::Documents::TransactionBuilder (DRY). Auditado.
    class AutoConfirmJob < ApplicationJob
      queue_as :default

      def perform(document_id)
        document = Document.find_by(id: document_id)
        return unless document&.source == "whatsapp"

        @incoming = IncomingMessage.find_by(document_id: document.id)
        return unless @incoming
        @channel = @incoming.workspace_channel

        builder = Aionis::Documents::TransactionBuilder.new(document)
        return reply_unreadable if Aionis::Confidence.low?(builder.confidence)

        high    = Aionis::Confidence.high?(builder.confidence)
        outcome = builder.save_once(status: high ? "confirmed" : "pending")
        tx      = outcome.transaction

        return reply_unreadable if tx.nil?
        # Reprocessamento: o documento já gerou lançamento e o cliente já foi avisado.
        return if tx.persisted? && !outcome.created
        raise ActiveRecord::RecordInvalid, tx unless outcome.created

        audit(high ? "Lançamento confirmado automaticamente" : "Lançamento pendente de revisão", transaction: tx)
        reply(high ? :confirmed : :review, tx)
      end

      private

      # A tarefa pode repetir (reinício da fila) e o documento pode ser relido: o
      # aviso de leitura ruim sai uma vez só por mensagem.
      def reply_unreadable
        reply(:low_confidence) unless OutgoingMessage.exists?(incoming_message_id: @incoming.id)
      end

      def reply(kind, transaction = nil)
        Aionis::Whatsapp::Responder.reply(incoming: @incoming, kind: kind, transaction: transaction)
      end

      def audit(reason, transaction:)
        AuditLog.log(
          action: "integration", origin: "integration",
          workspace: @channel.workspace, provider: @channel.provider,
          financial_transaction: transaction, document: transaction.document,
          reason: reason, metadata: { incoming_message_id: @incoming.id }
        )
      end
    end
  end
end
