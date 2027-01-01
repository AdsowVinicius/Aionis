# frozen_string_literal: true

module Aionis
  # Pergunta ao WhatsApp e à IA se respondem e guarda a resposta. É o que faz a
  # página de vendas e o app dizerem "em ativação" em vez de prometer o que está
  # fora do ar — e voltarem sozinhos quando a chave for corrigida.
  module ServiceHealth
    def self.refresh!
      ServiceCheck::NAMES.each { |name| record(name, *probe(name)) }
    end

    def self.probe(name)
      result = Aionis::Integrations.public_send(name).health
      [ result.success?, (result.message.to_s.truncate(200) unless result.success?) ]
    rescue StandardError => e
      [ false, "#{e.class}: #{e.message}".truncate(200) ]
    end

    def self.record(name, ok, detail)
      ServiceCheck.find_or_initialize_by(name: name).update!(ok: ok, detail: detail, checked_at: Time.current)
    end
  end
end
