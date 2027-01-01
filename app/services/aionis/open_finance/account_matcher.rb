# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Procura, dentro do espaço, a conta que já representa a que está chegando.
    # Primeiro pelo número; se os formatos não baterem, pelas movimentações.
    class AccountMatcher
      MIN_OVERLAP   = 5
      OVERLAP_RATIO = 0.8

      def initialize(workspace)
        @workspace = workspace
      end

      def by_identity(identity)
        @workspace.bank_accounts.order(Arel.sql("consent_id IS NULL"), :id).to_a
                  .select { |account| AccountIdentity.from_account(account).same_account?(identity) }
      end

      # rows: StatementImporter::Row. Só vale quando quase tudo coincide e há um
      # único candidato: juntar contas diferentes perderia movimentações.
      def by_overlap(identity, rows, candidates)
        found = candidates.select do |account|
          other = AccountIdentity.from_account(account)
          next false if identity.bank_code && other.bank_code && identity.bank_code != other.bank_code

          identity.compatible_kind?(other) && overlapping?(account, rows)
        end
        found.first if found.size == 1
      end

      private

      def overlapping?(account, rows)
        existing = account.bank_transactions.pluck(:posted_on, :direction, :amount_cents).reject { |date, *| date.nil? }
        return false if existing.empty?

        dates = existing.map(&:first)
        incoming = rows.select { |r| r.posted_on.between?(dates.min, dates.max) }
        return false if incoming.empty?

        first, last = incoming.map(&:posted_on).minmax
        stored = existing.select { |date, *| date.between?(first, last) }.tally
        common = incoming.map { |r| [ r.posted_on, r.direction, r.amount_cents ] }.tally
                         .sum { |key, count| [ count, stored.fetch(key, 0) ].min }

        common >= MIN_OVERLAP && common >= OVERLAP_RATIO * [ incoming.size, stored.values.sum ].min
      end
    end
  end
end
