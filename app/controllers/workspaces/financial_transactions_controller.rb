module Workspaces
  class FinancialTransactionsController < Workspaces::BaseController
    include Pagy::Backend

    before_action :set_transaction, only: [:show, :edit, :update, :destroy]

    def index
      @transactions = current_workspace.financial_transactions
                                       .includes(:category, :counterparty)

      if params[:kind].present? && FinancialTransaction.kinds.key?(params[:kind])
        @transactions = @transactions.where(kind: params[:kind])
      end

      if params[:status].present? && FinancialTransaction.statuses.key?(params[:status])
        @transactions = @transactions.where(status: params[:status])
      end

      if params[:category_id].present?
        @transactions = @transactions.where(category_id: params[:category_id])
      end

      if params[:counterparty_id].present?
        @transactions = @transactions.where(counterparty_id: params[:counterparty_id])
      end

      # Vindo de um aviso: a lista e a análise usam a mesma regra.
      foco = Aionis::Analytics::FocusAnalysis::TRANSACTIONS.find { |key| key.to_s == params[:foco] }
      if foco
        analysis = Aionis::Analytics::FocusAnalysis.new(current_workspace, foco, category_id: params[:category_id],
                                                                                 counterparty_id: params[:counterparty_id])
        @transactions = @transactions.where(id: analysis.scope.select(:id))
        @focus = analysis.call
      end

      if params[:q].present?
        @transactions = @transactions.where("description ILIKE ?", "%#{params[:q]}%")
      end

      if params[:period].present?
        year, month = params[:period].split("-").map(&:to_i)
        if year.to_i > 0 && month.to_i.between?(1, 12)
          range = Date.new(year, month, 1)..Date.new(year, month, 1).end_of_month
          @transactions = @transactions.where(transacted_on: range)
        end
      end

      @transactions = @transactions.order(transacted_on: :desc, created_at: :desc, id: :desc)

      if request.format.csv?
        return send_data Aionis::Exports::TransactionsCsv.call(@transactions),
                         filename: "aionis-lancamentos-#{Date.current}.csv", type: "text/csv; charset=utf-8"
      end

      # Resumo sempre sobre todos os lançamentos do workspace (sem filtros)
      base = current_workspace.financial_transactions.cash
      @summary_income_cents  = base.where(kind: "income").sum(FinancialTransaction::CASH_CENTS)
      @summary_expense_cents = base.where(kind: "expense").sum(FinancialTransaction::CASH_CENTS)
      @summary_balance_cents = @summary_income_cents - @summary_expense_cents
      @summary_count         = base.count

      @categories = Category.for_workspace(current_workspace).order(:name)
      @pagy, @transactions = pagy(@transactions)
    end

    def show; end

    def new
      @transaction = current_workspace.financial_transactions.new(
        transacted_on: Date.current,
        status: "pending"
      )
      prefill_from_params
      suggest_classification
      load_form_data
    end

    def create
      @transaction = current_workspace.financial_transactions.new(transaction_params)
      @transaction.origin = "manual"
      classification = classify(@transaction)
      link_counterparty_from_document

      saved = AuditLog.annotate(metadata: classification_metadata(@transaction)) do
        @transaction.save
      end

      if saved
        record_auto_classification(@transaction, classification)
        learn_from_correction(@transaction)
        redirect_to workspace_financial_transactions_path(current_workspace),
                    notice: "Lançamento criado com sucesso."
      else
        @prefilled_counterparty_id = params[:prefilled_counterparty_id]
        load_form_data
        render :new, status: :unprocessable_entity
      end
    end

    def edit
      load_form_data
    end

    def update
      # origin não pode ser alterado pelo usuário
      @transaction.assign_attributes(transaction_params)
      classification = classify(@transaction)

      saved = AuditLog.annotate(**update_annotation(@transaction)) do
        @transaction.save
      end

      if saved
        record_auto_classification(@transaction, classification)
        learn_from_correction(@transaction)
        redirect_to workspace_financial_transaction_path(current_workspace, @transaction),
                    notice: "Lançamento atualizado."
      else
        load_form_data
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      @transaction.destroy
      redirect_to workspace_financial_transactions_path(current_workspace),
                  notice: "Lançamento removido."
    end

    private

    def set_transaction
      @transaction = current_workspace.financial_transactions.find(params[:id])
    end

    def prefill_from_params
      if params[:document_id].present?
        doc = current_workspace.documents.find_by(id: params[:document_id])
        raise ActiveRecord::RecordNotFound unless doc
        @transaction.document = doc
        prefill_from_extraction(doc)
      end

      if params[:counterparty_id].present?
        cp = current_workspace.counterparties.find_by(id: params[:counterparty_id])
        raise ActiveRecord::RecordNotFound unless cp
        @transaction.counterparty = cp
      end

      if params[:category_id].present?
        cat = Category.for_workspace(current_workspace).find_by(id: params[:category_id])
        raise ActiveRecord::RecordNotFound unless cat
        @transaction.category = cat
      end
    end

    # Pré-preenche o lançamento a partir da última extração do documento
    # (parser fiscal de XML). Só preenche campos que o usuário ainda não passou
    # explicitamente e que a extração ofereceu. CPF/CNPJ permanece opcional.
    def prefill_from_extraction(doc)
      extraction = doc.latest_extraction
      suggestion = extraction&.suggested_transaction_data
      return if suggestion.blank?

      @suggested_from_extraction = true
      @suggested_confidence      = extraction.confidence_score
      # Texto bruto do OCR alimenta o motor de classificação (palavras-chave),
      # sem virar a descrição do lançamento.
      @classification_context_text = extraction.raw_text.presence

      @transaction.kind          = suggestion["kind"] if suggestion["kind"].present?
      @transaction.description   = suggestion["description"] if suggestion["description"].present?

      if suggestion["amount_cents"].present?
        @transaction.amount_cents = suggestion["amount_cents"].to_i
      end

      if suggestion["transacted_on"].present?
        @transaction.transacted_on = Date.parse(suggestion["transacted_on"]) rescue nil
      end

      if suggestion["due_on"].present?
        @transaction.settlement_status = "open"
        @transaction.due_on = Date.parse(suggestion["due_on"]) rescue nil
      end

      @transaction.counterparty_name_snapshot   = suggestion["counterparty_name_snapshot"]
      @transaction.counterparty_tax_id_snapshot = suggestion["counterparty_tax_id_snapshot"]
      @transaction.counterparty_tax_id_status   = suggestion["counterparty_tax_id_status"]

      # Se houver CPF/CNPJ válido, tenta vincular a um fornecedor já existente
      link_existing_counterparty(doc, suggestion["counterparty_tax_id_snapshot"])
    end

    def link_existing_counterparty(doc, tax_id_formatted)
      return if @transaction.counterparty_id.present?

      # Fallback: fornecedor já associado ao documento
      @transaction.counterparty =
        Aionis::Documents::CounterpartyLink.find_by_tax_id(current_workspace, tax_id_formatted) || doc.counterparty
      @prefilled_counterparty_id = @transaction.counterparty_id
    end

    # "Editar antes de criar": o mesmo vínculo da confirmação na tela. Cadastro
    # que veio marcado e o usuário tirou continua de fora.
    def link_counterparty_from_document
      return unless @transaction.document_id && @transaction.valid?
      return if @transaction.counterparty_id.blank? && params[:prefilled_counterparty_id].present?

      Aionis::Documents::CounterpartyLink.new(@transaction, @transaction.document.latest_extraction).call
    end

    def will_register_counterparty?
      return false unless @transaction.new_record?

      doc = current_workspace.documents.find_by(id: @transaction.document_id)
      doc.present? && Aionis::Documents::CounterpartyLink.new(@transaction, doc.latest_extraction).creatable?
    end

    def load_form_data
      @categories     = Category.for_workspace(current_workspace).order(:name)
      @counterparties = current_workspace.counterparties.order(:name)
      @documents      = current_workspace.documents.with_attached_file.order(created_at: :desc)
      @will_register_counterparty = will_register_counterparty?
    end

    # Sugestão do motor de classificação para exibir no formulário de novo
    # lançamento. Só roda quando há descrição e categoria ainda em branco.
    # Pré-preenche os campos (apenas os vazios) quando a confiança é média+ (>=61).
    def suggest_classification
      return if @transaction.description.blank? || @transaction.category_id.present?

      @classification_suggestion = Aionis::ClassificationEngine.for_transaction(
        @transaction, extra_text: @classification_context_text
      ).call
      if Aionis::Confidence.actionable?(@classification_suggestion.confidence)
        @transaction.apply_classification(@classification_suggestion, only_blank: true)
      end
    end

    # Classifica o lançamento antes de salvar. Categoria escolhida pelo usuário
    # é tratada como correção manual (alta confiança e vira histórico); caso
    # contrário aplica a sugestão do motor. Nunca bloqueia — categoria é opcional.
    # Retorna { suggestion:, manual:, auto_applied: } para a auditoria.
    def classify(transaction)
      suggestion = Aionis::ClassificationEngine.for_transaction(
        transaction, extra_text: classification_context_text(transaction)
      ).call

      if transaction.category_id.present?
        category = Category.for_workspace(current_workspace).find_by(id: transaction.category_id)
        transaction.cost_type    ||= category&.cost_type
        transaction.essentiality ||= category&.essentiality
        transaction.scope        ||= suggestion.scope
        transaction.recurrence   ||= suggestion.recurrence
        transaction.cost_center  ||= suggestion.cost_center
        transaction.classification_confidence = 100
        transaction.classification_source     = "manual"
        transaction.classification_reasons    = ["Categoria definida manualmente pelo usuário"]
        { suggestion: suggestion, manual: true, auto_applied: false }
      else
        transaction.apply_classification(suggestion, only_blank: true)
        { suggestion: suggestion, manual: false, auto_applied: transaction.category_id.present? }
      end
    end

    # Texto bruto do OCR do documento vinculado (se houver), usado como contexto
    # de palavras-chave para o motor de classificação.
    def classification_context_text(transaction)
      return @classification_context_text if defined?(@classification_context_text) && @classification_context_text
      return nil if transaction.document_id.blank?

      transaction.document&.latest_extraction&.raw_text.presence
    end

    # Metadados de classificação anexados ao log de criação.
    def classification_metadata(transaction)
      {
        classification_source:     transaction.classification_source,
        classification_confidence: transaction.classification_confidence
      }
    end

    # Define action/reason do log conforme a intenção do update.
    def update_annotation(transaction)
      if transaction.status_changed? && transaction.status == "confirmed"
        { action: "confirm", reason: "Lançamento confirmado pelo usuário" }
      elsif transaction.category_id_changed? && transaction.classification_source == "manual"
        { action: "reclassify", reason: "Reclassificado manualmente pelo usuário" }
      else
        {} # concern usa a ação padrão "update"
      end
    end

    # Registra um evento de decisão do motor quando a classificação foi
    # aplicada automaticamente (não escolhida pelo usuário). Distingue regra
    # (rule_execution) de histórico/genérico (auto_classify).
    def record_auto_classification(transaction, classification)
      return unless classification[:auto_applied]

      suggestion = classification[:suggestion]
      by_rule    = suggestion.source.to_s.start_with?("rule")

      AuditLog.log(
        action:                by_rule ? "rule_execution" : "auto_classify",
        origin:                by_rule ? "rule" : "system",
        workspace:             current_workspace,
        user:                  current_user,
        financial_transaction: transaction,
        auditable:             transaction,
        confidence:            suggestion.confidence,
        reason:                "Classificação automática (#{suggestion.source})",
        metadata:              {
          category_id: suggestion.category_id,
          source:      suggestion.source,
          reasons:     suggestion.reasons
        }
      )
    end

    # Aprende (ou reforça) uma regra de classificação a partir da correção
    # manual do usuário. Best-effort: nunca deve interromper o fluxo — se algo
    # falhar, apenas registra e segue.
    def learn_from_correction(transaction)
      Aionis::RuleLearner.for(transaction).call
    rescue => e
      Rails.logger.warn("[RuleLearner] não aprendeu regra: #{e.class}: #{e.message}")
    end

    def transaction_params
      params.require(:financial_transaction).permit(
        :kind, :description, :amount_brl, :transacted_on, :status,
        :category_id, :counterparty_id, :document_id,
        :cost_type, :essentiality, :scope, :recurrence, :cost_center, :settlement_status, :due_on,
        :counterparty_name_snapshot, :counterparty_tax_id_snapshot, :counterparty_tax_id_status
      )
    end
  end
end
