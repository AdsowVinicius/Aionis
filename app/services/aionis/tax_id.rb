# frozen_string_literal: true

module Aionis
  # CPF e CNPJ, inclusive o CNPJ com letras (em vigor desde julho de 2026):
  # normalizar é tirar a pontuação, nunca as letras.
  module TaxId
    def self.normalize(value)
      value.to_s.sub(/\A\s*(CPF|CNPJ)\s*:?/i, "").upcase.gsub(/[^A-Z0-9]/, "").presence
    end

    def self.valid?(value)
      clean = normalize(value)
      return false unless clean
      return CPF.valid?(clean) if clean.match?(/\A\d{11}\z/)

      clean.length == 14 && CNPJ.valid?(clean)
    end

    # Mesma pessoa: CPF igual, ou CNPJ de mesma raiz (matriz e filial).
    def self.same_owner?(one, other)
      a = normalize(one)
      b = normalize(other)
      return false unless a && b && a.length == b.length

      a.length == 14 ? a[0, 8] == b[0, 8] : a == b
    end
  end
end
