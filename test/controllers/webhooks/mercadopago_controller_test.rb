require "test_helper"

class Webhooks::MercadopagoControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    Aionis::Integrations.override(:payments,
      Aionis::Integrations::Payments::MercadoPagoProvider.new(access_token: "t", webhook_secret: "segredo"))
  end

  teardown { Aionis::Integrations.reset! }

  def signed_headers(id)
    mac = OpenSSL::HMAC.hexdigest("SHA256", "segredo", "id:#{id};request-id:r1;ts:1700;")
    { "x-signature" => "ts=1700,v1=#{mac}", "x-request-id" => "r1" }
  end

  test "notificação assinada é enfileirada" do
    assert_enqueued_with(job: Aionis::Billing::NotificationJob, args: [ "payment", "123" ]) do
      post "/webhooks/mercadopago?data.id=123&type=payment", headers: signed_headers("123")
    end
    assert_response :ok
  end

  test "sem assinatura válida nada acontece" do
    assert_no_enqueued_jobs do
      post "/webhooks/mercadopago?data.id=123&type=payment"
      assert_response :unauthorized
      post "/webhooks/mercadopago?data.id=999&type=payment", headers: signed_headers("123")
      assert_response :unauthorized
    end
  end
end
