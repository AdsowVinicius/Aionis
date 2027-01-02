module Accountant
  class WorkspacesController < BaseController
    skip_before_action :set_access, only: :index

    def index
      @accesses, @waiting = current_user.accountant_accesses.includes(workspace: :owner)
                                        .sort_by { |access| access.workspace.name.downcase }
                                        .partition(&:approved?)
    end

    def show
      @summary = Aionis::Analytics::MonthSummary.call(@workspace, on: month)
    end

    private

    def workspace_param = params[:id]
  end
end
