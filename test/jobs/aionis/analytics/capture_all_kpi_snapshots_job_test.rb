require "test_helper"

class Aionis::Analytics::CaptureAllKpiSnapshotsJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    user = User.create!(name: "K", email: "kpi_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspaces = %w[A B].map { |name| Workspace.create!(name: name, kind: "empresa", owner: user) }
  end

  test "enfileira uma foto do dia anterior para cada workspace" do
    assert_enqueued_jobs 2, only: Aionis::Analytics::CaptureKpiSnapshotJob do
      Aionis::Analytics::CaptureAllKpiSnapshotsJob.perform_now
    end

    @workspaces.each do |workspace|
      assert_enqueued_with(job: Aionis::Analytics::CaptureKpiSnapshotJob,
                           args: [ workspace.id, Date.yesterday.to_s ])
    end
  end

  test "rodar duas vezes mantém um snapshot por workspace no mês" do
    assert_difference -> { KpiSnapshot.count }, 2 do
      2.times { perform_enqueued_jobs { Aionis::Analytics::CaptureAllKpiSnapshotsJob.perform_now } }
    end
  end
end
