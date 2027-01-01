require "test_helper"
require_relative "../../../support/billing_helpers"

class Aionis::Billing::NotificationJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include BillingHelpers

  setup { enable_billing! }
  teardown { Aionis::Integrations.reset! }

  def answer_payment_with(result)
    @mp.define_singleton_method(:fetch_payment) { |_id| result }
  end

  test "Mercado Pago fora do ar: a notificação é repetida" do
    answer_payment_with(Aionis::Integrations::Result.pending(provider: "fake", message: "503"))

    assert_enqueued_with(job: Aionis::Billing::NotificationJob, args: [ "payment", "1" ]) do
      Aionis::Billing::NotificationJob.perform_now("payment", "1")
    end
  end

  test "resposta definitiva (não encontrado) não é repetida" do
    assert_no_enqueued_jobs { Aionis::Billing::NotificationJob.perform_now("payment", "nao-existe") }
  end

  test "fora da tarefa, a falha passageira continua sendo ignorada" do
    answer_payment_with(Aionis::Integrations::Result.pending(provider: "fake", message: "503"))

    assert_nothing_raised { Aionis::Billing::Sync.payment("1") }
  end

  test "provedor: 5xx, 429 e rede são passageiros; 404 não" do
    provider = Aionis::Integrations::Payments::MercadoPagoProvider.new(access_token: "t")

    assert_predicate fetch_with(provider, Net::HTTPServiceUnavailable, "503"), :pending?
    assert_predicate fetch_with(provider, Net::HTTPTooManyRequests, "429"), :pending?
    refute_predicate fetch_with(provider, Net::HTTPNotFound, "404"), :pending?
    assert_predicate with_http(-> { raise Net::ReadTimeout }) { provider.fetch_payment("1") }, :pending?
  end

  private

  def fetch_with(provider, klass, code)
    response = klass.new("1.1", code, "x")
    response.define_singleton_method(:body) { "{}" }
    with_http(-> { response }) { provider.fetch_payment("1") }
  end

  def with_http(answer)
    original = Net::HTTP.method(:start)
    Net::HTTP.define_singleton_method(:start) { |*, **| answer.call }
    yield
  ensure
    Net::HTTP.define_singleton_method(:start, original)
  end
end
