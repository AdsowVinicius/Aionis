require "test_helper"
require_relative "../../../support/open_finance_helpers"

class Aionis::OpenFinance::AvailabilityAndEnforcerTest < ActiveSupport::TestCase
  include OpenFinanceHelpers
  include ActiveJob::TestHelper

  Availability = Aionis::OpenFinance::Availability
  Enforcer = Aionis::OpenFinance::Enforcer

  setup { setup_open_finance! }
  teardown do
    ENV.delete("OPEN_FINANCE_ENABLED")
    ENV.delete("OPEN_FINANCE_MAX_CONNECTIONS")
    Aionis::Integrations.reset!
  end

  def sub = @workspace.subscription

  test "só com plano que inclui Open Finance, provedor configurado e chave ligada" do
    assert Availability.allowed?(@workspace)

    ENV["OPEN_FINANCE_ENABLED"] = "false"
    refute Availability.allowed?(@workspace)
    ENV.delete("OPEN_FINANCE_ENABLED")

    sub.update!(plan: @cpf)
    refute Availability.allowed?(@workspace)

    sub.update!(plan: @mei)
    Aionis::Integrations.override(:open_finance, Aionis::Integrations::OpenFinance::NullProvider.new)
    refute Availability.allowed?(@workspace)
  end

  test "teste grátis não conecta, nem com cartão cadastrado e nada pago" do
    sub.update!(status: "trial", trial_ends_at: 5.days.from_now, ends_at: nil)
    refute Availability.allowed?(@workspace)

    sub.update!(status: "active", trial_ends_at: 5.days.from_now, ends_at: 5.days.from_now)
    refute Availability.allowed?(@workspace)
  end

  test "sem assinatura ou com período vencido não conecta" do
    sub.update!(ends_at: 10.days.ago)
    refute Availability.allowed?(@workspace)

    sub.destroy!
    refute Availability.allowed?(@workspace.reload)
  end

  test "limite de bancos por espaço" do
    ENV["OPEN_FINANCE_MAX_CONNECTIONS"] = "1"
    assert Availability.slot_free?(@workspace)
    consent!
    refute Availability.slot_free?(@workspace)
  end

  test "rebaixar o plano revoga no provedor" do
    consent = consent!

    assert_enqueued_with(job: Aionis::OpenFinance::EnforcePlanJob) { sub.update!(plan: @cpf) }
    perform_enqueued_jobs

    assert_equal [ "item-1" ], @of.revoked
    assert consent.reload.revoked?
  end

  test "cancelar mantém a conexão até o fim do período pago e depois revoga" do
    consent = consent!
    perform_enqueued_jobs { sub.update!(status: "canceled", canceled_at: Time.current) }
    assert consent.reload.active?
    assert_empty @of.revoked

    travel 2.months do
      Enforcer.all
    end
    assert consent.reload.revoked?
    assert_equal [ "item-1" ], @of.revoked
  end

  test "provedor fora do ar: a conexão fica registrada para tentar de novo" do
    consent = consent!
    sub.update!(plan: @cpf)
    @of.down = true

    refute Enforcer.call(@workspace)
    assert consent.reload.active?
  end

  test "desligar a chave geral ou a cobrança não revoga ninguém" do
    consent!
    ENV["OPEN_FINANCE_ENABLED"] = "false"
    Enforcer.all

    Aionis::Integrations.override(:payments, Aionis::Integrations::Payments::NullProvider.new)
    sub.update!(plan: @cpf)
    Enforcer.all

    assert_empty @of.revoked
  end

  test "apagar o espaço revoga antes; se o provedor falhar, não apaga" do
    consent!
    @of.down = true
    refute @workspace.destroy
    assert Workspace.exists?(@workspace.id)

    @of.down = false
    assert @workspace.reload.destroy
    assert_equal [ "item-1" ], @of.revoked
    assert_equal 0, Consent.where(workspace_id: @workspace.id).count
  end
end
