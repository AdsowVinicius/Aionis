require "test_helper"
require_relative "../../../support/billing_helpers"

class Aionis::Admin::OverviewTest < ActiveSupport::TestCase
  include BillingHelpers

  setup { create_plans! }

  def workspace_with(status, **attrs)
    workspace = Workspace.create!(name: "Loja", kind: "mei", owner: create_user!)
    workspace.create_subscription!(plan: @mei, status: status, starts_at: 2.days.ago, **attrs)
    workspace
  end

  test "soma o consumo do teste grátis no mês e deixa assinante de fora" do
    trial = workspace_with("trial", trial_ends_at: 12.days.from_now)
    paying = workspace_with("active", ends_at: 1.month.from_now)
    2.times { BillingUsageEvent.record!(trial.id, :messages) }
    BillingUsageEvent.record!(trial.id, :documents)
    BillingUsageEvent.record!(paying.id, :messages)
    BillingUsageEvent.create!(workspace_id: trial.id, kind: "messages", created_at: 2.months.ago)

    usage = Aionis::Admin::Overview.new.trial_usage

    assert_equal 1, usage.active
    assert_equal 2, usage.messages
    assert_equal 1, usage.documents
    assert_equal 2500, usage.message_budget
    assert_equal [ [ trial.subscription, 1, 2 ] ],
                 usage.rows.map { |r| [ r.subscription, r.documents, r.messages ] }
  end

  test "teste encerrado e sem consumo no mês não aparece na lista" do
    workspace_with("trial", trial_ends_at: 3.months.ago)

    usage = Aionis::Admin::Overview.new.trial_usage

    assert_equal 0, usage.active
    assert_empty usage.rows
  end

  test "serviço nunca conferido aparece sem resultado" do
    assert_equal [ nil, nil ], Aionis::Admin::Overview.new.services.map(&:check)
  end

  test "sem a tabela da fila não há lista de falhas" do
    # Desfeito junto com a transação do teste.
    SolidQueue::Record.lease_connection.drop_table(:solid_queue_failed_executions, if_exists: true)

    assert_nil Aionis::Admin::Overview.new.failed_jobs
  end
end
