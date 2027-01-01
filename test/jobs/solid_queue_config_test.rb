require "test_helper"
require "puma"
require "puma/configuration"

# A fila roda dentro do Puma: configuração inválida derrubaria o app no deploy.
class SolidQueueConfigTest < ActiveSupport::TestCase
  test "queue.yml é válido em modo async e cabe no pool de conexões" do
    configuration = SolidQueue::Configuration.new(mode: :async, standalone: false)

    assert configuration.valid?, configuration.errors.full_messages.join("\n")
    assert_equal %w[dispatcher worker], configuration.configured_processes.map { |p| p.kind.to_s }.sort
  end

  test "agendamentos de produção são válidos" do
    tasks = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).fetch("production")

    tasks.each do |key, options|
      task = SolidQueue::RecurringTask.from_configuration(key, **options.symbolize_keys.merge(static: true))
      assert task.valid?, "#{key}: #{task.errors.full_messages.join(', ')}"
    end
    assert_equal "Aionis::ServiceCheckJob", tasks.dig("service_check", "class")
    assert_equal "Aionis::Analytics::CaptureAllKpiSnapshotsJob", tasks.dig("daily_kpi_snapshots", "class")
  end

  test "Puma liga a fila por padrão só em produção e obedece SOLID_QUEUE_IN_PUMA" do
    assert_equal :async, puma_queue_mode("production", nil)
    assert_equal :async, puma_queue_mode("production", "")
    assert_nil puma_queue_mode("production", "false")
    assert_nil puma_queue_mode("development", nil)
    assert_equal :async, puma_queue_mode("development", "true")
  end

  private

  def puma_queue_mode(rails_env, flag)
    original = ENV.to_h.slice("RAILS_ENV", "SOLID_QUEUE_IN_PUMA")
    ENV["RAILS_ENV"] = rails_env
    ENV["SOLID_QUEUE_IN_PUMA"] = flag
    configuration = Puma::Configuration.new(config_files: [ Rails.root.join("config/puma.rb").to_s ])
    configuration.clamp
    configuration.options[:solid_queue_mode]
  ensure
    %w[RAILS_ENV SOLID_QUEUE_IN_PUMA].each { |key| ENV[key] = original[key] }
  end
end
