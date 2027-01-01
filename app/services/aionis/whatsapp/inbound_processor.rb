# frozen_string_literal: true

module Aionis
  module Whatsapp
    # Primeiro passo do pipeline assíncrono (chamado pelo InboundJob):
    #   parse_inbound -> acha o Workspace pelo remetente (Workspace#whatsapp_number)
    #   -> provisiona o canal (só status) -> persiste IncomingMessage (dedup)
    #   -> ENFILEIRA o próximo passo (DownloadMediaJob p/ mídia; resposta p/ texto).
    #
    # NÃO baixa mídia nem processa OCR aqui (fica nos jobs seguintes). Não conhece
    # Meta/Evolution: tudo via Aionis::Integrations.whatsapp(provider:).
    class InboundProcessor
      def self.call(provider:, payload:, instance: nil) = new(provider:, payload:, instance:).call

      def initialize(provider:, payload:, instance: nil)
        @provider = provider
        @payload  = payload
        @instance = instance
      end

      def call
        result = whatsapp.parse_inbound(@payload)
        return unless result.success?

        @data = result.data
        return StatusUpdater.call(@data) if @data["event"] == "status"
        return if ignorable?

        @verification = NumberVerification.call(from: @data["from"], text: @data["text"])
        @workspace = @verification&.workspace || find_workspace
        return log("remetente não cadastrado (final #{@data['from'].to_s.last(4)})") unless @workspace

        @channel = WorkspaceChannel.provision(@workspace, provider: @provider)
        @channel.touch_event!

        @incoming = build_incoming
        return if @incoming.nil? # idempotência: já recebida

        audit("Mensagem recebida")
        @verification ? answer_verification : route
        @incoming
      rescue => e
        Rails.logger.error("[Whatsapp::InboundProcessor] #{e.class}: #{e.message}")
        @incoming&.failed!
        nil
      end

      private

      def ignorable?
        @data["event"] == "ignored" || @data["from_me"] || @data["wa_message_id"].blank?
      end

      # Identifica o workspace pelo número de QUEM ENVIOU (o número do Aionis é
      # único/global). O cliente registra o próprio número em Workspace#whatsapp_number.
      # Tolera o 9º dígito dos celulares BR (ver Workspace.whatsapp_number_variants).
      def find_workspace
        Workspace.find_by_whatsapp_number(@data["from"])
      end

      def build_incoming
        return nil if @channel.incoming_messages.exists?(wa_message_id: @data["wa_message_id"])

        @channel.incoming_messages.create!(
          workspace:     @channel.workspace,
          wa_message_id: @data["wa_message_id"],
          from_number:   @data["from"],
          push_name:     @data["push_name"],
          kind:          message_kind,
          text:          @data["text"],
          mime_type:     @data.dig("media", "mimetype"),
          payload:       { "raw" => @payload, "media" => @data["media"] },
          received_at:   parse_time(@data["received_at"]),
          status:        "received"
        )
      rescue ActiveRecord::RecordNotUnique
        nil # corrida de webhooks duplicados
      end

      def message_kind
        @data["type"].to_s.in?(IncomingMessage::KINDS) ? @data["type"] : "other"
      end

      # A mensagem com o código nunca segue para o agente: só recebe o resultado.
      def answer_verification
        kind = { verified: :number_verified, taken: :number_taken }.fetch(@verification.status, :code_invalid)
        audit("Número de WhatsApp confirmado") if @verification.status == :verified
        Aionis::Whatsapp::Responder.reply(incoming: @incoming, kind: kind)
        @incoming.processed!
      end

      # Enfileira o próximo passo conforme o tipo de mensagem.
      # Só o que custa dinheiro é barrado; a mensagem atual já está contada.
      def over_plan?
        access = Aionis::Billing::Access.new(@workspace)
        return true if access.trial_phone_reused?
        return true unless access.allows?(:messages, counted: true)

        @incoming.kind.in?(%w[document image]) && !access.allows?(:documents)
      end

      # Um aviso por dia: cada resposta tem custo.
      def answer_blocked
        warned = @channel.outgoing_messages.where(created_at: 1.day.ago..)
                         .where("body LIKE ?", "#{Aionis::Whatsapp::Responder::BLOCKED_PREFIX}%").exists?
        kind = Aionis::Billing::Access.new(@workspace).trial_phone_reused? ? :trial_used : :blocked
        Aionis::Whatsapp::Responder.reply(incoming: @incoming, kind: kind) unless warned
        @incoming.processed!
      end

      def route
        return answer_blocked if @incoming.kind.in?(%w[document image text]) && over_plan?

        case @incoming.kind
        when "document", "image"
          audit("Documento recebido — download enfileirado")
          Aionis::Whatsapp::DownloadMediaJob.perform_later(@incoming.id)
        when "audio"
          # Arquitetura preparada; processamento de áudio ainda não implementado.
          Aionis::Whatsapp::Responder.reply(incoming: @incoming, kind: :audio_unsupported)
          @incoming.processed!
        when "text"
          route_text
        else
          Aionis::Whatsapp::Responder.reply(incoming: @incoming, kind: :help)
          @incoming.processed!
        end
      end

      # Texto vai para o Agente Financeiro (job próprio — nada de IA aqui).
      # Sem IA configurada, mantém a resposta de ajuda de sempre.
      def route_text
        if Aionis::Agent.enabled?
          audit("Texto roteado ao Agente Financeiro")
          Aionis::Agent::WhatsappReplyJob.perform_later(@incoming.id)
        else
          Aionis::Whatsapp::Responder.reply(incoming: @incoming, kind: :help)
          @incoming.processed!
        end
      end

      def audit(reason)
        AuditLog.log(
          action: "integration", origin: "integration",
          workspace: @channel.workspace, provider: @channel.provider,
          reason: reason,
          metadata: { incoming_message_id: @incoming&.id, from: @data["from"], type: @data["type"] }
        )
      end

      def whatsapp = Aionis::Integrations.whatsapp(provider: @provider)

      def parse_time(str) = (Time.zone.parse(str.to_s) rescue nil) || Time.current
      def log(message)    = Rails.logger.info("[Whatsapp::InboundProcessor] #{message}")
    end
  end
end
