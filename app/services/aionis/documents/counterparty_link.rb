# frozen_string_literal: true

module Aionis
  module Documents
    # Vincula o lançamento de um documento ao fornecedor/cliente dono do
    # CPF/CNPJ lido, cadastrando quando ainda não existe (CLAUDE.md §2). É um
    # extra: sem número válido não faz nada, e nunca barra o lançamento.
    #
    #   Aionis::Documents::CounterpartyLink.new(transaction, extraction).call
    class CounterpartyLink
      # Cadastro do workspace com o mesmo número, com ou sem pontuação.
      def self.find_by_tax_id(workspace, tax_id)
        number = Aionis::TaxId.normalize(tax_id)
        return unless number

        workspace.counterparties.where.not(tax_id: nil).order(:id)
                 .find { |c| Aionis::TaxId.normalize(c.tax_id) == number }
      end

      def initialize(transaction, extraction)
        @transaction = transaction
        @extraction  = extraction
        @number      = Aionis::TaxId.normalize(transaction.counterparty_tax_id_snapshot)
      end

      # Chame só para um lançamento que vai ser gravado, para não sobrar cadastro.
      def call
        return unless applicable?

        link_in_savepoint
      rescue => e
        # Só a classe: a mensagem do banco traz o CPF/CNPJ.
        Rails.logger.warn("[CounterpartyLink] lançamento segue sem vínculo: #{e.class}")
        nil
      end

      # A gravação vai cadastrar alguém novo? (aviso do formulário)
      def creatable?
        applicable? && !users_own_number? && existing.nil?
      end

      private

      def applicable?
        @extraction.present? && Aionis::TaxId.valid?(@number)
      end

      # Savepoint: uma falha aqui não derruba a transação do lançamento.
      def link_in_savepoint
        Counterparty.transaction(requires_new: true) { link }
      rescue ActiveRecord::RecordNotUnique
        # Outra leitura cadastrou o mesmo número neste instante: agora é só achar.
        Counterparty.transaction(requires_new: true) { link }
      end

      def link
        counterparty = @transaction.counterparty || existing || register
        return unless counterparty

        # Fornecedor que também vira cliente (ou o contrário) passa a "ambos".
        if Aionis::TaxId.normalize(counterparty.tax_id) == @number && ![ kind, "both" ].include?(counterparty.kind)
          counterparty.update!(kind: "both")
        end
        @transaction.counterparty = counterparty
        link_document(counterparty)
      end

      def existing = self.class.find_by_tax_id(workspace, @number)

      def register
        return if users_own_number?

        workspace.counterparties.create!(
          name:          @transaction.counterparty_name_snapshot.presence || placeholder_name,
          kind:          kind,
          tax_id:        formatted_number,
          tax_id_source: source
        )
      end

      # O documento também aparece na página do fornecedor/cliente.
      def link_document(counterparty)
        Document.where(id: @transaction.document_id, workspace_id: @transaction.workspace_id, counterparty_id: nil)
                .update_all(counterparty_id: counterparty.id, updated_at: Time.current)
      end

      def workspace = @transaction.workspace

      def kind = @transaction.income? ? "client" : "supplier"

      def source
        @extraction.processor_name == Aionis::FiscalXmlParser::PROCESSOR_NAME ? "xml" : "ocr"
      end

      # Número de quem lançou, que nunca vira cadastro: o do workspace (ou de uma
      # filial) e o "CPF na nota".
      def users_own_number?
        Aionis::TaxId.same_owner?(@number, workspace.tax_id) || buyer_cpf?
      end

      # Cupom ou nota lidos por OCR: numa despesa, o CPF é o do comprador, não o
      # de quem vendeu. Cadastrar juntaria lojas diferentes sob o mesmo CPF.
      def buyer_cpf?
        source == "ocr" && @number.length == 11 && @transaction.expense? &&
          @extraction.raw_text.to_s.match?(Aionis::OcrNormalizer::SALE_RE)
      end

      def formatted_number
        (@number.length == 14 ? CNPJ : CPF).new(@number).formatted
      end

      # Nota sem nome legível. O CPF vai mascarado porque o nome aparece em listas.
      def placeholder_name
        return "CNPJ #{formatted_number}" if @number.length == 14

        "CPF ***.#{@number[3, 3]}.#{@number[6, 3]}-**"
      end
    end
  end
end
