module Workspaces
  # Tela de conciliação bancária: importar o extrato (OFX), ver os bancos
  # conectados e revisar as sugestões de match entre movimentações do banco e
  # lançamentos. Controller fino — as regras vivem em Aionis::OpenFinance.
  class ReconciliationsController < Workspaces::BaseController
    before_action :set_match, only: [:confirm, :reject]
    rate_limit to: 10, within: 1.minute, only: :import,
               with: -> { redirect_to workspace_reconciliations_path(current_workspace),
                                      alert: "Muitas importações seguidas. Espere um minuto." }

    STATUSES = %w[suggested confirmed rejected unmatched].freeze
    LIMIT = 100

    def index
      @status  = STATUSES.include?(params[:status]) ? params[:status] : "suggested"
      @counts  = current_workspace.reconciliation_matches.group(:status).count
      @counts["unmatched"] = unmatched.count

      if @status == "unmatched"
        @unmatched = unmatched.includes(:bank_account).order(posted_on: :desc, id: :desc).limit(LIMIT)
      else
        @matches = current_workspace.reconciliation_matches.where(status: @status)
                                    .includes(:bank_transaction, financial_transaction: :category)
                                    .order(score: :desc, created_at: :desc).limit(LIMIT)
      end

      load_connections
    end

    def import
      file = params[:file]
      return back(alert: "Escolha o arquivo OFX.") unless file.respond_to?(:read)
      if file.size > Aionis::OpenFinance::Ofx::Parser::MAX_BYTES
        return back(alert: "O arquivo passa de 5 MB. Exporte um período menor.")
      end

      result = Aionis::OpenFinance::OfxImport.call(workspace: current_workspace, data: file.read)
      return back(alert: result.error) unless result.success?

      back(notice: import_message(result), status: result.created.positive? ? landing_tab : nil)
    end

    def confirm
      Aionis::OpenFinance::ReconciliationReview.confirm(@match)
      redirect_to workspace_reconciliations_path(current_workspace), notice: "Conciliação confirmada."
    end

    def reject
      Aionis::OpenFinance::ReconciliationReview.reject(@match)
      redirect_to workspace_reconciliations_path(current_workspace), notice: "Sugestão rejeitada."
    end

    private

    def set_match
      @match = current_workspace.reconciliation_matches.find(params[:id])
    end

    # Movimentações sem lançamento e sem sugestão em aberto.
    def unmatched
      current_workspace.bank_transactions.unmatched
                       .where.not(id: current_workspace.reconciliation_matches.active.select(:bank_transaction_id))
    end

    def load_connections
      @connections = current_workspace.consents.connected.order(:id).includes(:bank_accounts)
      @owner = current_workspace.owner_id == current_user.id
      @can_connect = @owner && Aionis::OpenFinance::Availability.allowed?(current_workspace)
      @slot_free = @can_connect && Aionis::OpenFinance::Availability.slot_free?(current_workspace)
      @widget = Aionis::Integrations.open_finance.widget if @can_connect
    end

    def import_message(result)
      return "Nenhuma movimentação no arquivo." if result.created.zero? && result.duplicates.zero?
      return "Nada novo: este extrato já tinha sido importado." if result.created.zero?

      message = "Extrato importado: #{result.created} #{result.created == 1 ? 'movimentação nova' : 'movimentações novas'}"
      message += ", #{result.duplicates} já #{result.duplicates == 1 ? 'existia' : 'existiam'}" if result.duplicates.positive?
      message += "."
      message += " Ainda estamos conferindo com os seus lançamentos; atualize a página em instantes." if result.queued
      message
    end

    # Sem sugestões para revisar, mostra o que entrou sem lançamento.
    def landing_tab
      current_workspace.reconciliation_matches.suggested.exists? ? "suggested" : "unmatched"
    end

    def back(status: nil, **flash_options)
      redirect_to workspace_reconciliations_path(current_workspace, status: status), **flash_options
    end
  end
end
