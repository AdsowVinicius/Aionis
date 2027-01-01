# frozen_string_literal: true

module Aionis
  module Analytics
    # Foto diária dos indicadores: uma tarefa por workspace, para a falha de um
    # não derrubar os outros. Roda de madrugada e fotografa o dia anterior, assim
    # o último dia do mês entra inteiro. Repetir é inofensivo (um snapshot por mês).
    class CaptureAllKpiSnapshotsJob < ApplicationJob
      queue_as :default

      def perform(on = nil)
        date = (on || Date.yesterday).to_s

        Workspace.in_batches(of: 500) do |batch|
          ActiveJob.perform_all_later(batch.ids.map { |id| CaptureKpiSnapshotJob.new(id, date) })
        end
      end
    end
  end
end
