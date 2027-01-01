# frozen_string_literal: true

module Aionis
  module Whatsapp
    # Comprova a posse de um número: a mensagem "AIONIS 123456" precisa chegar
    # DO PRÓPRIO número cadastrado, com o código daquele workspace.
    class NumberVerification
      MESSAGE = /\A\s*AIONIS[\s\-]*(\d{6})\s*\z/i

      # status: :verified, :taken (já confirmado em outro workspace) ou :invalid
      Outcome = Struct.new(:status, :workspace)

      # nil quando o texto não é uma mensagem de confirmação.
      def self.call(from:, text:)
        code = text.to_s[MESSAGE, 1]
        code && new(from, code).call
      end

      def initialize(from, code)
        @key  = Workspace.whatsapp_key_for(from)
        @code = code
      end

      def call
        workspace = pending_workspace
        return Outcome.new(:invalid, nil) unless workspace

        # Quem já confirmou o número não perde o vínculo para outro workspace:
        # é preciso removê-lo lá primeiro (evita troca induzida por link).
        return Outcome.new(:taken, workspace) if Workspace.find_by_whatsapp_number(@key)

        # Condicional e atômico: se o número foi trocado desde a leitura, não vale.
        confirmed = Workspace.where(id: workspace.id, whatsapp_key: @key, whatsapp_verification_code: @code)
                             .update_all(whatsapp_verified_at: Time.current, whatsapp_verification_code: nil,
                                         whatsapp_verification_sent_at: nil, updated_at: Time.current)
        return Outcome.new(:invalid, nil) if confirmed.zero?

        workspace.reload
        TrialPhone.claim!(workspace)
        Outcome.new(:verified, workspace)
      rescue ActiveRecord::RecordNotUnique
        Outcome.new(:taken, workspace)
      end

      private

      def pending_workspace
        return nil if @key.blank?

        Workspace.where(whatsapp_key: @key, whatsapp_verification_code: @code, whatsapp_verified_at: nil)
                 .where(whatsapp_verification_sent_at: Workspace::VERIFICATION_TTL.ago..)
                 .first
      end
    end
  end
end
