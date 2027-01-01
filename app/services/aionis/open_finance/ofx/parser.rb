# frozen_string_literal: true

require "bigdecimal"
require "cgi"

module Aionis
  module OpenFinance
    module Ofx
      # Lê extrato OFX 1.x (SGML, tags sem fechamento) e 2.x (XML), de conta
      # corrente, poupança e cartão. Não grava nada.
      class Parser
        class Error < StandardError; end

        MAX_BYTES        = 5 * 1024 * 1024
        MAX_TRANSACTIONS = 5_000
        MAX_STATEMENTS   = 20

        Statement = Struct.new(:bank_code, :bank_name, :branch, :account_id, :kind, :currency,
                               :balance_cents, :transactions, keyword_init: true)
        # amount_cents com sinal: negativo = saiu da conta.
        Transaction = Struct.new(:fitid, :posted_on, :amount_cents, :name, :memo, keyword_init: true)

        STATEMENTS = %w[STMTRS CCSTMTRS].freeze
        ACCOUNTS   = %w[BANKACCTFROM CCACCTFROM].freeze
        KINDS      = { "CHECKING" => "checking", "SAVINGS" => "savings", "MONEYMRKT" => "savings" }.freeze

        def self.call(data) = new(data).call

        def initialize(data)
          @data = data.to_s.b
        end

        def call
          raise Error, "O arquivo passa de 5 MB. Exporte um período menor." if @data.bytesize > MAX_BYTES

          statements = read(decode)
          raise Error, "Este arquivo não parece um extrato OFX." if statements.empty?
          if statements.any? { |s| s.account_id.blank? }
            raise Error, "O extrato não informa o número da conta. Baixe o arquivo OFX novamente no banco."
          end
          if statements.any? { |s| s.currency.present? && s.currency.upcase != "BRL" }
            raise Error, "Por enquanto só importamos extratos em reais."
          end

          statements
        end

        private

        # UTF-8 quando for válido; senão Windows-1252 (cobre o Latin-1), que é o
        # que os bancos usam. O cabeçalho do arquivo nem sempre diz a verdade.
        def decode
          text = @data.dup.force_encoding(Encoding::UTF_8)
          unless text.valid_encoding?
            text = @data.dup.force_encoding(Encoding::Windows_1252)
                        .encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
          end
          text.delete_prefix("\uFEFF").delete("\u0000")
        end

        def read(text)
          start = text =~ /<OFX>/i
          raise Error, "Este arquivo não parece um extrato OFX." unless start

          body = unwrap_cdata(text[start..])

          statements = []
          statement = transaction = block = nil
          bank_name = nil
          count = 0

          body.scan(%r{<(/?)([A-Za-z][A-Za-z0-9_.]*)\s*/?>([^<]*)}) do |closing, raw_tag, raw_value|
            tag = raw_tag.upcase

            if closing == "/"
              case tag
              when "STMTTRN", "BANKTRANLIST"
                count += keep(statement, transaction)
                transaction = nil
              when *STATEMENTS
                count += keep(statement, transaction)
                statement = transaction = nil
              when *ACCOUNTS, "LEDGERBAL"
                block = nil
              end
              raise Error, "O extrato tem lançamentos demais. Exporte um período menor." if count > MAX_TRANSACTIONS
              next
            end

            case tag
            when *STATEMENTS
              raise Error, "O arquivo tem contas demais. Exporte uma conta por vez." if statements.size >= MAX_STATEMENTS

              statement = Statement.new(kind: tag == "CCSTMTRS" ? "credit" : "checking",
                                        bank_name: bank_name, transactions: [])
              statements << statement
              block = nil
            when *ACCOUNTS, "LEDGERBAL"
              block = tag
            when "STMTTRN"
              count += keep(statement, transaction)
              transaction = {}
            else
              value = CGI.unescapeHTML(raw_value).squish
              next if value.empty?

              if transaction
                # PAYEE, BANKACCTTO etc. repetem tags; vale a primeira.
                transaction[tag] ||= value
              elsif tag == "ORG"
                bank_name = value
              elsif statement
                read_statement_field(statement, block, tag, value)
              end
            end
          end
          count += keep(statement, transaction)
          raise Error, "O extrato tem lançamentos demais. Exporte um período menor." if count > MAX_TRANSACTIONS

          statements
        end

        # Sem expressão regular: um arquivo montado de má-fé não trava o servidor.
        def unwrap_cdata(text)
          head, *chunks = text.split("<![CDATA[", -1)
          chunks.map! do |chunk|
            inside, _, rest = chunk.partition("]]>")
            CGI.escapeHTML(inside) + rest
          end
          head.to_s + chunks.join
        end

        def read_statement_field(statement, block, tag, value)
          case block
          when "BANKACCTFROM", "CCACCTFROM"
            case tag
            when "BANKID"   then statement.bank_code = value
            when "BRANCHID" then statement.branch = value
            when "ACCTID"   then statement.account_id = value
            when "ACCTTYPE" then statement.kind = KINDS.fetch(value.upcase, "other")
            end
          when "LEDGERBAL"
            statement.balance_cents = cents(value) if tag == "BALAMT"
          else
            statement.currency = value if tag == "CURDEF"
          end
        end

        # Guarda o lançamento se tiver data e valor; devolve quantos guardou.
        def keep(statement, fields)
          return 0 unless statement && fields

          date = parse_date(fields["DTPOSTED"])
          amount = cents(fields["TRNAMT"])
          return 0 if date.nil? || amount.nil? || amount.zero?

          statement.transactions << Transaction.new(fitid: fields["FITID"], posted_on: date, amount_cents: amount,
                                                    name: fields["NAME"], memo: fields["MEMO"])
          1
        end

        # "20260105", "20260105120000[-3:BRT]": vale o dia escrito no arquivo.
        def parse_date(value)
          match = value.to_s.match(/\A(\d{4})(\d{2})(\d{2})/) or return nil

          Date.new(*match.captures.map(&:to_i))
        rescue Date::Error
          nil
        end

        # Aceita "-1234.56", "-1234,56" e "-1.234,56".
        def cents(value)
          text = value.to_s.gsub(/[^\d,.\-+]/, "")
          return nil if text !~ /\d/

          if text.include?(",") && text.include?(".")
            decimal = text.rindex(",") > text.rindex(".") ? "," : "."
            text = text.delete(decimal == "," ? "." : ",").tr(",", ".")
          elsif text.count(".") > 1 || text.count(",") > 1
            text = text.delete(".,")
          else
            text = text.tr(",", ".")
          end

          number = (BigDecimal(text) * 100).round.to_i
          number.abs < 10**13 ? number : nil
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
