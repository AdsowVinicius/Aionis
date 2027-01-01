require "test_helper"

# Contrato atual da Pluggy (cursor, estados da conexão, webhook). Sem rede.
class Aionis::Integrations::OpenFinance::PluggyContractTest < ActiveSupport::TestCase
  Resp = Struct.new(:code, :body)
  Provider = Aionis::Integrations::OpenFinance::PluggyProvider

  # handler recebe (método, url, cabeçalhos, corpo) e devolve [ código, json ]
  def provider(**settings, &handler)
    @calls = []
    http = lambda do |method, url, headers, body|
      @calls << [ method, url, headers, body ]
      next Resp.new(200, { apiKey: "K#{@calls.count { |c| c[1].end_with?('/auth') }}" }.to_json) if url.end_with?("/auth")

      code, json = handler.call(method, url, headers, body)
      Resp.new(code, json.to_json)
    end
    Provider.new({ client_id: "cid", client_secret: "sec", http: http }.merge(settings))
  end

  test "connect token identifica o espaço sem dado pessoal e serve para reconectar" do
    p = provider { [ 200, { accessToken: "TK" } ] }
    p.create_consent(workspace_id: 7, redirect_url: nil, connection_id: "abc-123")
    body = JSON.parse(@calls.last[3])

    assert_equal "abc-123", body["itemId"]
    assert_equal({ "clientUserId" => "aionis-ws-7", "avoidDuplicates" => true }, body["options"])
    assert_equal 7, p.workspace_id_from("aionis-ws-7")
    assert_nil p.workspace_id_from("aionis-ws-7x")
  end

  test "movimentações: segue o cursor, pula pendentes e usa a data do Brasil" do
    p = provider do |_m, url, _h, _b|
      if url.include?("after=c2")
        [ 200, { results: [ { id: "t3", amount: 30, type: "CREDIT", date: "2026-03-10T00:00:00.000Z" } ], next: nil } ]
      else
        [ 200, { results: [
          { id: "t1", amount: -10.5, type: "DEBIT", date: "2026-03-10T01:30:00.000Z",
            paymentData: { payer: { documentNumber: { value: "123" } } }, providerId: "bk1" },
          { id: "t2", amount: 99, type: "DEBIT", status: "PENDING", date: "2026-04-01T00:00:00.000Z" }
        ], next: "?accountId=a&after=c2" } ]
      end
    end
    list = p.fetch_transactions(account_id: "a", from: "2026-01-01", to: "2026-03-31").data["transactions"]

    assert_equal %w[t1 t3], list.map { |t| t["external_id"] }
    assert_equal [ 1_050, 3_000 ], list.map { |t| t["amount_cents"] }
    assert_equal [ "2026-03-09", "2026-03-10" ], list.map { |t| t["date"] }
    assert_equal({ "providerId" => "bk1" }, list.first["raw"])
    assert_includes @calls[1][1], "/v2/transactions?accountId=a&dateFrom=2026-01-01"
  end

  test "contas: banco, agência e número pelo transferNumber" do
    p = provider do
      [ 200, { totalPages: 1, results: [
        { id: "a1", type: "BANK", subtype: "CHECKING_ACCOUNT", number: "12345-6", balance: 1,
          bankData: { transferNumber: "341/0001/12345-6" } },
        { id: "a2", type: "BANK", subtype: "CHECKING_ACCOUNT", number: "0001/12345-0" },
        { id: "a3", type: "CREDIT", subtype: "CREDIT_CARD", number: "xxxx8670" }
      ] } ]
    end
    accounts = p.fetch_accounts(consent_id: "item").data["accounts"]

    assert_equal [ "341", "0001", "12345-6" ], accounts[0].values_at("bank_code", "branch", "number")
    assert_equal [ nil, "0001", "12345-0" ], accounts[1].values_at("bank_code", "branch", "number")
    assert_equal "credit", accounts[2]["kind"]
  end

  test "estados da conexão" do
    {
      [ "UPDATED", "SUCCESS" ] => "active", [ "UPDATING", "CREATED" ] => "updating",
      [ "LOGIN_ERROR", "INVALID_CREDENTIALS" ] => "login_error",
      [ "LOGIN_ERROR", "USER_AUTHORIZATION_EXPIRED" ] => "expired",
      [ "LOGIN_ERROR", "USER_AUTHORIZATION_REVOKED" ] => "consent_revoked",
      [ "WAITING_USER_INPUT", "WAITING_USER_INPUT" ] => "waiting_user",
      [ "OUTDATED", "INVALID_CREDENTIALS_MFA" ] => "waiting_user",
      [ "OUTDATED", "SITE_NOT_AVAILABLE" ] => "error"
    }.each do |(status, execution), expected|
      p = provider { [ 200, { id: "i", status: status, executionStatus: execution, clientUserId: "aionis-ws-1" } ] }
      assert_equal expected, p.fetch_connection(consent_id: "i").data["status"], "#{status}/#{execution}"
    end
  end

  test "chave vencida é renovada uma vez" do
    attempts = 0
    p = provider { (attempts += 1) == 1 ? [ 403, {} ] : [ 200, { results: [] } ] }

    assert p.fetch_accounts(consent_id: "i").success?
    assert_equal 2, @calls.count { |c| c[1].end_with?("/auth") }
    assert_equal "K2", @calls.last[2]["X-API-KEY"]
  end

  test "apagar conexão: 404 é sucesso, 500 não; id estranho nem é enviado" do
    assert provider { [ 404, {} ] }.revoke_consent(consent_id: "i").success?
    assert_equal 500, provider { [ 500, {} ] }.revoke_consent(consent_id: "i").data["http_status"]

    p = provider { [ 200, {} ] }
    refute p.revoke_consent(consent_id: "../accounts").success?
    assert_empty @calls
  end

  test "queda de rede vira erro passageiro" do
    p = Provider.new(client_id: "c", client_secret: "s", http: ->(*) { raise Errno::ECONNREFUSED })

    assert_raises(Aionis::OpenFinance::TransientError) do
      Aionis::OpenFinance::TransientError.check!(p.fetch_accounts(consent_id: "i"))
    end
  end

  test "webhook: sem segredo configurado recusa tudo" do
    refute Provider.new.valid_webhook?(headers: { "X-Webhook-Secret" => "" }, raw_body: "{}")
  end

  test "webhook: cabeçalho secreto" do
    p = Provider.new(webhook_secret: "abc")

    assert p.valid_webhook?(headers: { "X-Webhook-Secret" => "abc" }, raw_body: "{}")
    assert p.valid_webhook?(headers: { "Authorization" => "Bearer abc" }, raw_body: "{}")
    refute p.valid_webhook?(headers: { "X-Webhook-Secret" => "abd" }, raw_body: "{}")
    refute p.valid_webhook?(headers: {}, raw_body: "{}")
  end

  test "webhook: assinatura HMAC, com prazo" do
    p = Provider.new(webhook_signing_secret: "whsec_x")
    body = '{"event":"item/updated"}'
    sign = ->(t) { { "X-Pluggy-Signature" => "t=#{t},v1=#{OpenSSL::HMAC.hexdigest('SHA256', 'whsec_x', "#{t}.#{body}")}" } }

    assert p.valid_webhook?(headers: sign.call(Time.current.to_i), raw_body: body)
    refute p.valid_webhook?(headers: sign.call(Time.current.to_i), raw_body: body + " ")
    refute p.valid_webhook?(headers: sign.call(10.minutes.ago.to_i), raw_body: body)
    refute p.valid_webhook?(headers: {}, raw_body: body)
  end

  test "webhook: só eventos conhecidos, com id válido" do
    p = Provider.new

    assert_equal "transactions_changed",
                 p.parse_webhook("event" => "transactions/created", "eventId" => "e", "itemId" => "i")["kind"]
    assert_nil p.parse_webhook("event" => "payment_intent/completed", "eventId" => "e", "itemId" => "i")
    assert_nil p.parse_webhook("event" => "item/updated", "eventId" => "e", "itemId" => "../x")
    assert_nil p.parse_webhook("event" => "item/updated", "itemId" => "i")
  end
end
