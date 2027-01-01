class Admin::DashboardController < Admin::BaseController
  def show
    @overview = Aionis::Admin::Overview.new
  end
end
