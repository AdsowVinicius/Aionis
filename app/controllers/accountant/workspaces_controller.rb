module Accountant
  class WorkspacesController < BaseController
    skip_before_action :set_access, only: :index

    def index
      @accesses = current_user.accountant_accesses.active.includes(workspace: :owner)
                              .sort_by { |access| access.workspace.name.downcase }
    end

    def show
      @summary = Aionis::Analytics::MonthSummary.call(@workspace, on: month)
    end

    private

    def workspace_param = params[:id]
  end
end
