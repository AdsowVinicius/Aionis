require "test_helper"
require_relative "../../support/billing_helpers"

class Admin::DashboardControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include BillingHelpers

  class Dead < Aionis::Integrations::BaseProvider
    def health = Aionis::Integrations::Result.error(provider: "fake", message: "token vencido")
  end

  class Alive < Aionis::Integrations::BaseProvider
    def health = Aionis::Integrations::Result.ok(provider: "fake", data: {})
  end

  setup do
    create_plans!
    @owner = create_user!("dono")
    @owner.update!(admin: true)
    @client = create_user!("cliente")
    @workspace = Workspace.create!(name: "Padaria da Ana", kind: "mei", owner: @client, tax_id: "11.222.333/0001-81")
  end

  teardown { Aionis::Integrations.reset! }

  test "visitante e usuário comum recebem 404" do
    [ nil, @client ].each do |user|
      sign_in user if user

      get "/admin"
      assert_response :not_found
      post "/admin/service_checks"
      assert_response :not_found
    end
    assert_equal 0, ServiceCheck.count
  end

  test "mostra cadastros, assinaturas, pagamentos, checkouts e teste grátis" do
    subscription = @workspace.create_subscription!(plan: @mei, status: "active", price_cents: 4990,
                                                   starts_at: 1.day.ago, ends_at: 1.month.from_now)
    BillingPayment.create!(workspace: @workspace, subscription: subscription, plan: @mei, mp_payment_id: "p1",
                           amount_cents: 4990, status: "approved", paid_at: Time.current)
    BillingCheckout.create!(workspace: @workspace, subscription: subscription, plan: @mei,
                            payment_method: "pix", amount_cents: 7990)
    trial = Workspace.create!(name: "Oficina do Beto", kind: "cpf", owner: create_user!("teste"))
    trial.create_subscription!(plan: @cpf, status: "trial", starts_at: 1.day.ago, trial_ends_at: 13.days.from_now)

    sign_in @owner
    get admin_root_path

    assert_response :success
    assert_select "#assinaturas td", "Padaria da Ana"
    assert_select "#assinaturas td", "Ativa"
    assert_select "#assinaturas td", "Teste grátis"
    assert_select "#pagamentos td", "Aprovado"
    assert_select "#pagamentos td", /49,90/
    assert_select "#checkouts td", "Pix ou boleto"
    assert_select "#checkouts td", /79,90/
    assert_select "#teste-gratis td", "Oficina do Beto"
    assert_select "#usuarios td", @client.email
    assert_select "#servicos", /Ainda não conferido/
  end

  test "não mostra lançamentos, documentos nem CPF/CNPJ dos clientes" do
    @workspace.financial_transactions.create!(kind: "expense", description: "Segredo da padaria",
                                              amount_cents: 123_456, origin: "manual")
    document = @workspace.documents.new(notes: "Anotação particular")
    document.file.attach(io: StringIO.new("%PDF-1.4"), filename: "nota-secreta.pdf", content_type: "application/pdf")
    document.save!

    sign_in @owner
    get admin_root_path

    assert_response :success
    [ "Segredo da padaria", "Anotação particular", "nota-secreta", "1.234,56", @workspace.tax_id, "11222333000181" ].each do |secret|
      assert_not_includes response.body, secret
    end
  end

  test "verificar agora pergunta aos serviços e mostra o resultado" do
    Aionis::Integrations.override(:whatsapp, Dead.new)
    Aionis::Integrations.override(:ai, Alive.new)
    sign_in @owner

    post admin_service_checks_path
    assert_redirected_to admin_root_path
    follow_redirect!

    assert_select "#servicos li", /WhatsApp\s+Fora do ar/
    assert_select "#servicos li", /token vencido/
    assert_select "#servicos li", /Inteligência artificial\s+Respondendo/
  end

  test "mostra as tarefas com falha sem a mensagem nem os argumentos" do
    create_failed_job!
    sign_in @owner

    get admin_root_path

    assert_select "#tarefas h2", /Tarefas com falha \(1\)/
    assert_select "#tarefas td", "Aionis::ServiceCheckJob"
    assert_select "#tarefas td", "RuntimeError"
    assert_not_includes response.body, "dado do cliente"
  ensure
    [ SolidQueue::Job, SolidQueue::FailedExecution ].each(&:reset_column_information)
    SolidQueue::Record.lease_connection.schema_cache.clear!
  end

  test "cadastro pelo site não consegue criar admin" do
    post user_registration_path, params: { user: { name: "Esperto", email: "esperto@t.test", admin: "1",
                                                   password: "senha1234", password_confirmation: "senha1234",
                                                   terms_of_service: "1" } }

    assert_not User.find_by!(email: "esperto@t.test").admin?
  end

  private

  # Cria as tabelas da fila só dentro da transação do teste, se ainda não houver.
  def create_failed_job!
    db = SolidQueue::Record.lease_connection
    db.create_table(:solid_queue_jobs, if_not_exists: true) do |t|
      t.string :queue_name, null: false
      t.string :class_name, null: false
      t.text :arguments
      t.integer :priority, null: false, default: 0
      t.timestamps
    end
    db.create_table(:solid_queue_failed_executions, if_not_exists: true) do |t|
      t.bigint :job_id, null: false
      t.text :error
      t.datetime :created_at, null: false
    end
    [ SolidQueue::Job, SolidQueue::FailedExecution ].each(&:reset_column_information)

    now = Time.current
    job_id = SolidQueue::Job.insert_all!([ { queue_name: "default", class_name: "Aionis::ServiceCheckJob",
                                             arguments: { "texto" => "dado do cliente" },
                                             created_at: now, updated_at: now } ], returning: :id).first["id"]
    SolidQueue::FailedExecution.insert_all!([ { job_id: job_id, created_at: now,
                                                error: { "exception_class" => "RuntimeError",
                                                         "message" => "falhou com dado do cliente" } } ])
  end
end
