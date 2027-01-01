# frozen_string_literal: true

module Aionis
  # O app consegue mandar e-mail? Sem SMTP nas variáveis de ambiente, nada sai:
  # a tela precisa dizer isso em vez de fingir que enviou.
  # O envio em si é configurado em config/environments/production.rb.
  module Mailing
    def self.configured?
      return false if ENV["SMTP_ADDRESS"].blank?

      # Usuário sem senha é configuração pela metade: o envio falharia.
      ENV["SMTP_USERNAME"].blank? || ENV["SMTP_PASSWORD"].present?
    end

    # Remetente dos e-mails do app.
    def self.from = ENV["SMTP_FROM"].presence || Aionis::Support.email
  end
end
