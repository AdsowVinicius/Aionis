# Mercado Pago de mentira, em memória: nenhum teste sai para a rede.
class FakePayments < Aionis::Integrations::Payments::Base
  attr_reader :subscriptions, :preferences, :payments, :authorized, :updated
  attr_accessor :down

  def initialize
    super({})
    @subscriptions, @preferences, @payments, @authorized, @updated = {}, {}, {}, {}, []
  end

  def configured? = true

  def create_subscription(attrs, key: nil) = create(@subscriptions, "pre", attrs)
  def create_preference(attrs, key: nil)   = create(@preferences, "pref", attrs)

  def update_subscription(id, attrs)
    return offline if down

    @updated << [ id, attrs.deep_stringify_keys ]
    @subscriptions[id]&.deep_merge!(attrs.deep_stringify_keys)
    ok(@subscriptions[id] || {})
  end

  def fetch_subscription(id)       = found(@subscriptions[id.to_s])
  def fetch_payment(id)            = found(@payments[id.to_s])
  def fetch_authorized_payment(id) = found(@authorized[id.to_s])
  def search_payments(reference)   = ok("results" => @payments.values.select { |p| p["external_reference"] == reference })
  def search_authorized_payments(id) = ok("results" => @authorized.values.select { |a| a["preapproval_id"] == id })

  # O cliente autoriza o cartão na página do Mercado Pago.
  def authorize!(preapproval_id) = @subscriptions.fetch(preapproval_id)["status"] = "authorized"

  # Cobrança mensal da assinatura.
  def charge!(preapproval_id, payment_id:, amount:, status: "approved", at: Time.current)
    @authorized[payment_id] = { "preapproval_id" => preapproval_id, "transaction_amount" => amount,
                                "debit_date" => at.iso8601, "payment" => { "id" => payment_id, "status" => status } }
  end

  # Pix/boleto pago.
  def pay!(reference, payment_id:, amount:, status: "approved", at: Time.current)
    @payments[payment_id] = { "id" => payment_id, "external_reference" => reference, "status" => status,
                              "transaction_amount" => amount, "currency_id" => "BRL", "date_approved" => at.iso8601 }
  end

  private

  def create(store, prefix, attrs)
    return offline if down

    id = "#{prefix}#{SecureRandom.hex(4)}"
    store[id] = attrs.deep_stringify_keys.merge("id" => id, "init_point" => "https://mp.test/#{id}")
    ok(store[id])
  end

  def ok(data)      = Aionis::Integrations::Result.ok(provider: "fake", data: data.deep_dup)
  def found(data)   = data ? ok(data) : Aionis::Integrations::Result.error(provider: "fake", message: "404")
  def offline       = Aionis::Integrations::Result.error(provider: "fake", message: "fora do ar")
end

module BillingHelpers
  def enable_billing!
    @mp = FakePayments.new
    Aionis::Integrations.override(:payments, @mp)
  end

  def create_plans!
    YAML.load_file(Rails.root.join("config/aionis/plans.yml")).each do |slug, attrs|
      Plan.create!(attrs.merge("slug" => slug))
    end
    @cpf = Plan.find_by!(slug: "cpf")
    @mei = Plan.find_by!(slug: "mei")
  end

  def create_user!(prefix = "bill")
    User.create!(name: "Cliente", email: "#{prefix}_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
  end

  def checkout!(workspace, plan, method)
    Aionis::Billing::Checkout.call(workspace: workspace, plan: plan, method: method,
                                   payer_email: "pagador@t.test", return_url: "https://app.test/volta",
                                   notification_url: "https://app.test/webhooks/mercadopago")
  end
end
