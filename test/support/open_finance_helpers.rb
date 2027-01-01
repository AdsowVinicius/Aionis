require_relative "billing_helpers"

# Provedor de Open Finance de mentira, em memória: nenhum teste sai para a rede.
class FakeOpenFinance < Aionis::Integrations::OpenFinance::Base
  attr_reader :revoked, :connections, :accounts, :transactions, :created
  attr_accessor :down

  def initialize
    super({})
    @connections, @accounts, @transactions, @revoked, @created = {}, {}, {}, [], []
  end

  def configured? = true
  def provider_key = "pluggy"
  def widget = { script_url: "https://widget.test/connect.js", include_sandbox: true }

  def create_consent(workspace_id:, redirect_url:, connection_id: nil)
    return offline if down

    @created << [ workspace_id, connection_id ]
    ok("connect_token" => "TK#{@created.size}", "redirect_url" => nil, "expires_at" => nil)
  end

  def connect!(id, workspace, status: "active", **extra)
    @connections[id] = { "external_id" => id, "owner_reference" => owner_reference(workspace.id),
                         "status" => status, "institution" => "Banco X" }.merge(extra.stringify_keys)
  end

  def fetch_connection(consent_id:)
    return offline if down

    found = @connections[consent_id]
    found ? ok(found) : error("404", 404)
  end

  def add_account(connection_id, id, **attrs)
    (@accounts[connection_id] ||= []) << { "external_id" => id, "name" => "Conta", "institution" => "Itaú",
                                           "bank_code" => "341", "branch" => "0001", "number" => "12345-6",
                                           "kind" => "checking", "currency" => "BRL",
                                           "balance_cents" => 100_00 }.merge(attrs.stringify_keys)
  end

  def add_transaction(account_id, id, date, cents, description: "COMPRA", direction: "debit")
    (@transactions[account_id] ||= []) << { "external_id" => id, "amount_cents" => cents, "direction" => direction,
                                            "date" => date.to_s, "description" => description, "raw" => {} }
  end

  def fetch_accounts(consent_id:) = down ? offline : ok("accounts" => @accounts.fetch(consent_id, []))

  def fetch_transactions(account_id:, from:, to:)
    down ? offline : ok("transactions" => @transactions.fetch(account_id, []))
  end

  def revoke_consent(consent_id:)
    return offline if down

    @revoked << consent_id
    ok({})
  end

  def valid_webhook?(headers:, raw_body:) = headers["X-Webhook-Secret"] == "s3gredo"

  def parse_webhook(payload)
    Aionis::Integrations::OpenFinance::PluggyProvider.new.parse_webhook(payload)
  end

  private

  def ok(data) = Aionis::Integrations::Result.ok(provider: "pluggy", data: data.deep_dup)
  def offline = error("fora do ar", 503)

  def error(message, status)
    Aionis::Integrations::Result.error(provider: "pluggy", message: message, data: { "http_status" => status })
  end
end

module OpenFinanceHelpers
  include BillingHelpers

  def setup_open_finance!
    enable_billing!
    create_plans!
    @mei.update!(includes_open_finance: true)
    @of = FakeOpenFinance.new
    Aionis::Integrations.override(:open_finance, @of)
    @user = create_user!("of")
    @workspace = Workspace.create!(name: "WS", kind: "mei", owner: @user)
    subscribe!(@workspace, @mei)
  end

  def subscribe!(workspace, plan, **attrs)
    workspace.create_subscription!({ plan: plan, status: "active", starts_at: 1.month.ago,
                                     ends_at: 1.month.from_now }.merge(attrs))
  end

  def consent!(id: "item-1", workspace: @workspace, status: "active")
    @of.connect!(id, workspace, status: status)
    workspace.consents.create!(provider: "pluggy", external_id: id, status: status)
  end
end
