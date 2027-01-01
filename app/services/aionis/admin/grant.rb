# frozen_string_literal: true

module Aionis
  module Admin
    # Torna admin (dono) um usuário que já tem conta.
    class Grant
      Outcome = Struct.new(:user, :error, keyword_init: true) do
        def success? = error.nil?
      end

      def self.call(email)
        email = email.to_s.strip.downcase
        return Outcome.new(error: "Informe o e-mail: bin/rails admin:grant EMAIL=voce@exemplo.com") if email.blank?

        user = User.find_by(email: email)
        return Outcome.new(error: "Não há conta com esse e-mail. Crie a conta no site e rode de novo.") unless user

        user.update_columns(admin: true, updated_at: Time.current)
        AuditLog.log(action: "update", origin: "system", auditable: user, reason: "Acesso de dono (admin) concedido")
        Outcome.new(user: user)
      end
    end
  end
end
