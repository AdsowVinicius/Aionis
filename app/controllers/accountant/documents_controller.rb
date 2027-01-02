module Accountant
  class DocumentsController < BaseController
    include ServesDocumentFile

    before_action :set_document, only: %i[show file]

    def index
      documents = @workspace.documents.with_attached_file.includes(:document_extractions)
      documents = documents.where(created_at: month.in_time_zone.all_month) unless whole_period?
      @pagy, @documents = pagy(documents.order(created_at: :desc, id: :desc))
    end

    def show
      @reading      = @document.latest_extraction&.suggested_transaction_data || {}
      @transactions = @document.financial_transactions.order(created_at: :desc).limit(10)
    end

    def file
      @access.record_download!("Contador abriu o arquivo do documento ##{@document.id}")
      send_document_file(@document)
    end

    private

    def set_document
      @document = @workspace.documents.find(params[:id])
    end
  end
end
