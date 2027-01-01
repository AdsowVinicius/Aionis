module Workspaces
  class DocumentsController < Workspaces::BaseController
    # Só estes abrem no navegador. XML e o resto baixam: um XML pode carregar
    # script, e ele rodaria no domínio do app.
    INLINE_CONTENT_TYPES = %w[application/pdf image/jpeg image/png].freeze

    # Quem não é do espaço recebe 404 no arquivo, não um redirecionamento.
    skip_before_action :require_workspace!, only: :file

    before_action :set_document, only: [:show, :destroy, :trigger, :review, :confirm]

    def index
      @documents = current_workspace.documents
                                    .with_attached_file
                                    .includes(:document_extractions)
                                    .order(created_at: :desc)

      # Vindo de um aviso: só os documentos naquela situação, com a análise.
      @status = %w[review pending failed].find { |s| s == params[:status] }
      if @status
        @documents = @documents.where(status: @status)
        @focus = Aionis::Analytics::FocusAnalysis.new(current_workspace, "#{@status}_documents").call
      end

      base = current_workspace.documents
      @total_count     = base.count
      @pending_count   = base.where(status: "pending").count
      @processed_count = base.where(status: "processed").count
      @failed_count    = base.where(status: "failed").count
    end

    def file
      raise ActiveRecord::RecordNotFound unless current_workspace

      attachment = current_workspace.documents.find(params[:id]).file
      return head :not_found unless attachment.attached?

      blob = attachment.blob
      inline = params[:disposition] != "attachment" && blob.content_type.in?(INLINE_CONTENT_TYPES)
      response.headers["Cache-Control"] = "private, no-store"
      send_data blob.download, filename: blob.filename.to_s, type: blob.content_type,
                               disposition: inline ? "inline" : "attachment"
    rescue ActiveStorage::FileNotFoundError
      head :not_found
    end

    def show
      @extractions    = @document.document_extractions.order(created_at: :desc)
      @transactions   = @document.financial_transactions.order(created_at: :desc).limit(10)
    end

    def trigger
      return blocked unless billing_access.active?

      # Ler de novo um arquivo já lido gasta cota como um documento novo.
      reread = @document.document_extractions.exists?
      return blocked if reread && !billing_access.allows?(:documents)

      # Um processamento por vez: clique repetido não abre várias leituras.
      claimed = current_workspace.documents.where(id: @document.id)
                                 .where("status <> 'processing' OR updated_at < ?", 10.minutes.ago)
                                 .update_all(status: "processing", updated_at: Time.current)
      if claimed.zero?
        return redirect_to workspace_document_path(current_workspace, @document),
                           alert: "Este documento já está sendo lido."
      end

      BillingUsageEvent.record!(current_workspace.id, :documents) if reread
      ProcessDocumentJob.perform_later(@document.id)
      redirect_to workspace_document_path(current_workspace, @document),
                  notice: "Documento enviado para processamento."
    end

    # Tela de revisão da leitura automática (OCR/IA): mostra a confiança, os
    # campos extraídos e o texto bruto para o usuário confirmar ou corrigir.
    def review
      @extraction = @document.latest_extraction
      @builder    = Aionis::Documents::TransactionBuilder.new(@document)
      @transaction = @builder.build
    end

    # Confirma a leitura revisada e cria o lançamento a partir da extração.
    def confirm
      outcome = Aionis::Documents::TransactionBuilder.new(@document).save_once(status: "confirmed")
      transaction = outcome.transaction

      if transaction.nil?
        redirect_to review_workspace_document_path(current_workspace, @document),
                    alert: "Não há valor suficiente na leitura para criar um lançamento. Edite manualmente."
        return
      end

      if outcome.created
        AuditLog.log(
          action: "confirm", origin: "user",
          workspace: current_workspace, document: @document,
          financial_transaction: transaction,
          reason: "Leitura revisada e confirmada pelo usuário",
          confidence: @document.latest_extraction&.confidence_score
        )
        redirect_to workspace_financial_transaction_path(current_workspace, transaction),
                    notice: "Lançamento criado a partir da leitura do documento."
      elsif transaction.persisted?
        redirect_to workspace_financial_transaction_path(current_workspace, transaction),
                    notice: "Este documento já tem um lançamento."
      else
        redirect_to review_workspace_document_path(current_workspace, @document),
                    alert: "Não foi possível criar o lançamento. Revise os dados."
      end
    end

    def new
      @document = current_workspace.documents.new
    end

    def create
      return blocked unless billing_access.allows?(:documents)

      @document = current_workspace.documents.new(document_params)
      @document.source = "web"
      # Já nasce "em leitura": ninguém dispara uma segunda leitura (fora da cota)
      # enquanto a primeira está na fila.
      @document.status = "processing"

      if @document.save
        ProcessDocumentJob.perform_later(@document.id) # enviou, já começa a ler
        redirect_to workspace_document_path(current_workspace, @document),
                    notice: "Documento enviado com sucesso."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def destroy
      @document.file.purge if @document.file.attached?
      @document.destroy
      redirect_to workspace_documents_path(current_workspace),
                  notice: "Documento removido."
    end

    private

    def billing_access = Aionis::Billing::Access.new(current_workspace)

    def blocked
      redirect_to workspace_billing_path(current_workspace),
                  alert: "A leitura automática está pausada: o teste terminou ou o limite do plano foi atingido."
    end

    def set_document
      @document = current_workspace.documents.find(params[:id])
    end

    def document_params
      params.require(:document).permit(:file, :notes)
    end
  end
end
