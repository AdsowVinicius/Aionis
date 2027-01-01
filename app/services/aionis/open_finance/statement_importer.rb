# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Grava as movimentações de uma conta sem duplicar: nem ao receber de novo da
    # mesma origem, nem quando a mesma movimentação vem do OFX e da API.
    #
    # Cada origem tem sua chave (ofx_key / api_key). Uma movimentação que chega
    # por uma origem "adota" a que só existe pela outra (mesmo valor e data, ou
    # um dia de diferença), uma para uma.
    class StatementImporter
      Row = Struct.new(:key, :amount_cents, :direction, :posted_on, :description, :raw, keyword_init: true)
      Outcome = Struct.new(:created, :changed, :duplicates, keyword_init: true)

      def self.call(account, rows, source:) = new(account, rows, source: source).call

      def initialize(account, rows, source:)
        @account = account
        @column  = { ofx: :ofx_key, api: :api_key }.fetch(source)
        @source  = source
        @rows    = rows.select { |r| r.posted_on && r.amount_cents.to_i.positive? && r.key.present? }.uniq(&:key)
      end

      def call
        outcome = Outcome.new(created: [], changed: [], duplicates: 0)
        return outcome if @rows.empty?

        @account.with_lock do
          @existing = load_existing
          @by_value = @existing.group_by { |t| [ t.direction, t.amount_cents ] }
          @claimed  = {}
          pending = match_by_key(@rows, outcome)
          pending = claim(pending, outcome, fingerprint: true) if @source == :ofx
          pending = claim(pending, outcome, days: 0)
          pending = claim(pending, outcome, days: 1)
          pending.each { |row| outcome.created << create(row) }
        end
        outcome
      end

      private

      def load_existing
        keys = @rows.map(&:key)
        @period = @rows.map(&:posted_on).minmax
        first, last = @period
        scope = @account.bank_transactions
        found = scope.where(posted_on: (first - 1)..(last + 1)).or(scope.where(@column => keys))
        found = found.or(scope.where(external_id: keys)) if @source == :api
        found.order(:id).to_a
      end

      def match_by_key(rows, outcome)
        by_key = @existing.select { |t| t[@column] }.index_by { |t| t[@column] }
        by_external = @source == :api ? @existing.index_by(&:external_id) : {}

        rows.reject do |row|
          found = by_key[row.key] || by_external[row.key]
          next false unless found && !@claimed[found.id]

          @claimed[found.id] = true
          outcome.duplicates += 1
          found[@column] ||= row.key
          refresh(found, row, outcome)
          found.save! if found.changed?
          true
        end
      end

      # fingerprint: o banco trocou o FITID entre duas exportações.
      # days: a mesma movimentação vista só pela outra origem.
      def claim(rows, outcome, days: 0, fingerprint: false)
        rows.reject do |row|
          found = @by_value.fetch([ row.direction, row.amount_cents ], []).find do |t|
            next false if @claimed[t.id]
            next false unless t.posted_on && (t.posted_on - row.posted_on).abs.to_i == days
            # Dia vizinho só dentro do período recebido: fora dele é outra movimentação.
            next false if days.positive? && !t.posted_on.between?(*@period)

            fingerprint ? t.ofx_key && normalize(t.description) == normalize(row.description) : t[@column].nil?
          end
          next false unless found

          @claimed[found.id] = true
          outcome.duplicates += 1
          found.update!(@column => row.key) unless fingerprint
          true
        end
      end

      # A API corrige dados de movimentações que só ela conhece.
      def refresh(found, row, outcome)
        return unless @source == :api && found.ofx_key.nil? && found.pending?

        found.assign_attributes(amount_cents: row.amount_cents, direction: row.direction,
                                posted_on: row.posted_on, description: row.description)
        return unless found.amount_cents_changed? || found.direction_changed? || found.posted_on_changed?

        found.reconciliation_matches.suggested.delete_all
        outcome.changed << found
      end

      def create(row)
        @account.bank_transactions.create!(
          :workspace_id => @account.workspace_id,
          @column       => row.key,
          :external_id  => @source == :api ? row.key : "ofx:#{row.key}",
          :amount_cents => row.amount_cents,
          :direction    => row.direction,
          :posted_on    => row.posted_on,
          :description  => row.description,
          :raw          => row.raw || {}
        )
      end

      def normalize(text)
        I18n.transliterate(text.to_s).downcase.gsub(/[^a-z0-9]/, "")
      end
    end
  end
end
