module Aionis
  class ServiceCheckJob < ApplicationJob
    queue_as :default

    def perform = Aionis::ServiceHealth.refresh!
  end
end
