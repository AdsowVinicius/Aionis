# frozen_string_literal: true

module Aionis
  # Contato de suporte mostrado ao cliente (ajuda e recuperação de senha).
  # Vem de config/aionis/legal.yml, o mesmo das páginas legais.
  module Support
    def self.config
      @config ||= YAML.load_file(Rails.root.join("config", "aionis", "legal.yml")) || {}
    end

    def self.email = config["contact_email"]

    # Só um número atendido por gente: o whatsapp_number é o do robô.
    def self.whatsapp = config["support_whatsapp"].presence

    def self.whatsapp_url
      digits = whatsapp.to_s.gsub(/\D/, "")
      "https://wa.me/#{digits}" if digits.present?
    end
  end
end
