require "test_helper"

# LGPD: telefone, nome, conteúdo de mensagem e CPF/CNPJ não vão para o log.
class LogPrivacyTest < ActionDispatch::IntegrationTest
  PHONE = "5512999998888"
  PERSONAL = [ PHONE, "Maria Cliente", "paguei o aluguel", "123.456.789-09", "maria@t.test" ].freeze

  META = {
    "object" => "whatsapp_business_account",
    "entry" => [ { "changes" => [ { "value" => {
      "contacts" => [ { "profile" => { "name" => "Maria Cliente" }, "wa_id" => PHONE } ],
      "messages" => [ { "from" => PHONE, "id" => "wamid.1", "text" => { "body" => "paguei o aluguel" } } ],
      "statuses" => [ { "recipient_id" => PHONE } ]
    } } ] } ]
  }.freeze

  EVOLUTION = {
    "event" => "messages.upsert", "sender" => "#{PHONE}@s.whatsapp.net",
    "data" => { "key" => { "remoteJid" => "#{PHONE}@s.whatsapp.net" }, "pushName" => "Maria Cliente",
                "message" => { "conversation" => "paguei o aluguel" } }
  }.freeze

  FORMS = {
    "user" => { "name" => "Maria Cliente", "email" => "maria@t.test" },
    "workspace" => { "tax_id" => "123.456.789-09", "whatsapp_number" => PHONE },
    "counterparty" => { "cpf" => "123.456.789-09", "telefone" => PHONE },
    "message" => "paguei o aluguel", "mensagem" => "paguei o aluguel", "texto" => "paguei o aluguel",
    "financial_transaction" => { "description" => "paguei o aluguel", "counterparty_name_snapshot" => "Maria Cliente" },
    "q" => "Maria Cliente"
  }.freeze

  def filtered(params) = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(params)

  def capture(owner)
    io = StringIO.new
    original = owner.logger
    owner.logger = ActiveSupport::Logger.new(io)
    yield
    io.string
  ensure
    owner.logger = original
  end

  test "filtra os dados pessoais do webhook e dos formulários" do
    [ META, EVOLUTION, FORMS ].each do |params|
      text = filtered(params).to_s
      PERSONAL.each { |value| assert_not_includes text, value }
    end
  end

  test "mantém o que serve para depurar" do
    kept = { "controller" => "documents", "action" => "show", "id" => "7", "workspace_id" => "3", "plan" => "mei" }

    assert_equal kept, filtered(kept)
  end

  test "o log da requisição do webhook não tem telefone nem texto" do
    log = capture(ActionController::Base) do
      post whatsapp_meta_webhook_path, params: META.to_json, headers: { "CONTENT_TYPE" => "application/json" }
    end

    assert_match "Parameters:", log
    PERSONAL.each { |value| assert_not_includes log, value }
  end

  test "o job de entrada do WhatsApp não registra os argumentos" do
    log = capture(ActiveJob::Base) { Aionis::Whatsapp::InboundJob.perform_later("meta_cloud", META) }

    assert_match "InboundJob", log
    PERSONAL.each { |value| assert_not_includes log, value }
    assert_not ActionMailer::MailDeliveryJob.log_arguments?
  end

  test "remetente desconhecido aparece no log só com o final do número" do
    payload = { "object" => "whatsapp_business_account", "entry" => [ { "changes" => [ { "field" => "messages", "value" => {
      "messages" => [ { "from" => PHONE, "id" => "wamid.x", "type" => "text", "timestamp" => "1",
                        "text" => { "body" => "oi" } } ] } } ] } ] }

    log = capture(Rails) { Aionis::Whatsapp::InboundProcessor.call(provider: "meta_cloud", payload: payload) }

    assert_match "final 8888", log
    assert_not_includes log, PHONE
  end

  test "em produção o envio simulado não mostra número nem texto" do
    provider = Aionis::Integrations::Whatsapp::DryRunProvider.new
    provider.define_singleton_method(:show_personal_data?) { false } # o que vale em produção

    log = capture(Rails) { provider.send_text(to: PHONE, body: "paguei o aluguel") }

    assert_match "final 8888", log
    assert_not_includes log, PHONE
    assert_not_includes log, "paguei o aluguel"
  end
end
