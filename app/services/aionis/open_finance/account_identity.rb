# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Identidade de uma conta (banco, agência, número, tipo), para reconhecer a
    # mesma conta vinda do arquivo OFX e da API, que escrevem de jeitos diferentes.
    class AccountIdentity
      MIN_DIGITS = 4
      # Sem o código do banco dos dois lados (ex.: cartão), só número longo vale.
      MIN_DIGITS_WITHOUT_BANK = 8

      attr_reader :bank_code, :branch, :number, :kind

      def self.from_account(account)
        new(bank_code: account.bank_code, branch: account.branch, number: account.number, kind: account.kind)
      end

      # Código COMPE com 3 dígitos ("0341" -> "341", "1" -> "001").
      def self.normalize_bank_code(value)
        number = value.to_s[/\d+/].to_i
        number.positive? && number < 1000 ? format("%03d", number) : nil
      end

      def initialize(bank_code:, number:, branch: nil, kind: nil)
        @bank_code = self.class.normalize_bank_code(bank_code)
        # Número com letras (ex.: identificador de cartão) não serve de comparação.
        @number = number.to_s.match?(/[a-wyz]/i) ? "" : number.to_s.gsub(/\D/, "")
        @branch = branch.to_s.gsub(/\D/, "")
        @kind = kind.to_s
      end

      def same_account?(other)
        return false if bank_code && other.bank_code && bank_code != other.bank_code
        return false unless compatible_kind?(other)

        minimum = bank_code && other.bank_code ? MIN_DIGITS : MIN_DIGITS_WITHOUT_BANK
        return false if [ number, other.number ].any? { |n| strip(n).length < minimum }

        if strip(number) == strip(other.number)
          branch.empty? || other.branch.empty? || strip(branch) == strip(other.branch)
        else
          joined?(self, other) || joined?(other, self)
        end
      end

      def compatible_kind?(other)
        return false if (kind == "credit") != (other.kind == "credit")

        [ kind, other.kind ].sort != %w[checking savings]
      end

      private

      # Alguns bancos mandam agência e conta juntas no número da conta.
      def joined?(whole, parts)
        parts.branch.present? && strip(parts.branch + parts.number) == strip(whole.number)
      end

      def strip(digits) = digits.sub(/\A0+/, "")
    end
  end
end
