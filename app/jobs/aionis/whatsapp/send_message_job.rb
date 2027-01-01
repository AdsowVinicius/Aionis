# frozen_string_literal: true

require "net/http"
require "openssl"

module Aionis
  module Whatsapp
    # Envia uma OutgoingMessage via provider, com retries e backoff exponencial.
    # Toda saída passa por Aionis::Integrations.whatsapp(provider:) -> provider
    # concreto (Meta/Evolution), com as credenciais do canal. Rate limit/5xx da
    # Meta viram falha transitória (Result pending) e disparam novo retry.
    class SendMessageJob < ApplicationJob
      queue_as :default

      # A requisição nem chegou a sair: repetir não duplica a mensagem.
      NOT_SENT_ERRORS = [
        Net::OpenTimeout, SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ENETUNREACH
      ].freeze
      # A resposta se perdeu depois do envio: a Meta pode ter recebido. Não repete.
      UNKNOWN_OUTCOME_ERRORS = [
        Net::ReadTimeout, Net::WriteTimeout, Errno::ECONNRESET, Errno::EPIPE, EOFError, OpenSSL::SSL::SSLError
      ].freeze
      # Marca em `error` enquanto a chamada está no ar.
      IN_FLIGHT = "envio em andamento"

      retry_on DeliveryError, *NOT_SENT_ERRORS, attempts: 5, wait: :polynomially_longer do |job, error|
        job.give_up("Envio WhatsApp falhou após retries: #{error.message}")
      end

      discard_on(*UNKNOWN_OUTCOME_ERRORS) do |job, error|
        job.give_up("Envio WhatsApp sem confirmação, não repetido: #{error.class}")
      end

      def perform(outgoing_id)
        outgoing = OutgoingMessage.find_by(id: outgoing_id)
        return unless outgoing&.pending?
        # A fila devolveu uma tarefa interrompida no meio do envio (reinício).
        return give_up("Envio interrompido por reinício, não repetido", outgoing) if outgoing.error == IN_FLIGHT

        channel = outgoing.workspace_channel
        outgoing.update!(attempts: outgoing.attempts + 1, error: IN_FLIGHT)

        result = deliver(outgoing, channel)

        if result.success?
          settle(outgoing, channel, result)
        else
          # Result pending (429/5xx) ou error → retry com backoff.
          outgoing.update!(error: result.message.to_s.truncate(500))
          raise DeliveryError, (result.message.presence || "Falha ao enviar mensagem")
        end
      end

      # Chamado também pelos blocos de retry_on/discard_on.
      def give_up(reason, outgoing = OutgoingMessage.find_by(id: arguments.first))
        return unless outgoing

        outgoing.mark_failed!(reason)
        AuditLog.log(
          action: "integration", origin: "integration",
          workspace: outgoing.workspace, provider: outgoing.workspace_channel.provider,
          reason: reason,
          metadata: { outgoing_message_id: outgoing.id, attempts: outgoing.attempts }
        )
      end

      private

      def deliver(outgoing, channel)
        provider_for(channel).send_text(
          to:          outgoing.to_number,
          body:        outgoing.body,
          instance:    channel.instance,
          credentials: channel.credentials
        )
      rescue *NOT_SENT_ERRORS => e
        outgoing.update!(error: e.class.name)
        raise
      end

      # Em dry-run resolve o DryRunProvider (não chama a Meta); caso contrário, o
      # provider real do canal. A decisão fica no job — a Integration Layer segue
      # intacta (o DryRunProvider implementa o mesmo contrato Whatsapp::Base).
      def provider_for(channel)
        key = Aionis::Integrations.whatsapp_dry_run? ? "dry_run" : channel.provider
        Aionis::Integrations.whatsapp(provider: key)
      end

      # O status vem de QUEM respondeu (result.provider): "dry_run" não foi à Meta.
      def settle(outgoing, channel, result)
        dry_run = result.provider == "dry_run"
        outgoing.error = nil
        dry_run ? outgoing.mark_dry_run!(result.data["message_id"])
                : outgoing.mark_sent!(result.data["message_id"])

        AuditLog.log(
          action: "integration", origin: "integration",
          workspace: outgoing.workspace, provider: channel.provider,
          reason: dry_run ? "WhatsApp em dry-run — envio suprimido (não foi à Meta)" : "Mensagem WhatsApp enviada",
          metadata: { outgoing_message_id: outgoing.id, to: outgoing.to_number, dry_run: dry_run }
        )
      end
    end
  end
end
