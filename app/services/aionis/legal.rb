# frozen_string_literal: true

module Aionis
  # Dados das páginas legais (config/aionis/legal.yml).
  module Legal
    def self.config
      YAML.load_file(Rails.root.join("config", "aionis", "legal.yml")) || {}
    rescue Errno::ENOENT
      {}
    end

    # Versão dos Termos gravada junto com o aceite de cada pessoa.
    def self.terms_version = config["terms_updated_at"].to_s
  end
end
