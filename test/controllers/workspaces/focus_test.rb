require "test_helper"

# Avisos clicáveis: cada um abre a área já filtrada, com a análise no topo.
class Workspaces::FocusTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  class FakeAi
    attr_reader :prompts

    def initialize(text = "Você está no limite.\n- Cobre o cliente hoje.")
      @text = text
      @prompts = []
    end

    def configured? = true
    def provider_key = "anthropic"

    def chat(messages:, **)
      @prompts << messages.first[:content]
      Aionis::Integrations::Result.ok(provider: "anthropic", data: {
        "content" => [ { "type" => "thinking", "thinking" => "" }, { "type" => "text", "text" => @text } ],
        "usage" => { "input_tokens" => 10, "output_tokens" => 5, "cost_cents" => 0.01 }
      })
    end
  end

  setup do
    @user = User.create!(name: "Foco", email: "foco_#{SecureRandom.hex(4)}@aionis.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS Foco", kind: "empresa", owner: @user)
    sign_in @user
  end

  teardown { Aionis::Integrations.reset! }

  def tx(description:, kind: "expense", cents: 10_000, **extra)
    @workspace.financial_transactions.create!({ kind: kind, description: description, amount_cents: cents,
                                                origin: "manual", status: "confirmed", transacted_on: Date.current }.merge(extra))
  end

  def bill(description:, due_on:, kind: "expense", cents: 10_000)
    tx(description: description, kind: kind, cents: cents, status: "pending", settlement_status: "open", due_on: due_on)
  end

  test "aviso de conta vencida leva às vencidas, com a análise no topo" do
    bill(description: "Energia atrasada", due_on: Date.current - 5, cents: 45_000)
    bill(description: "Aluguel do mês que vem", due_on: Date.current + 20)

    get workspace_dashboard_path(@workspace)
    assert_select "#painel-resumo a[href=?]", workspace_payables_path(@workspace, filter: "overdue")

    get workspace_payables_path(@workspace, filter: "overdue")
    assert_select "section[aria-label=Análise]" do
      assert_select "h2", "Contas vencidas"
      assert_select "dd", "5 dias"
    end
    assert_match "Energia atrasada", response.body
    assert_no_match "Aluguel do mês que vem", response.body
  end

  test "lançamentos sem categoria: lista e análise usam a mesma regra" do
    category = @workspace.categories.create!(name: "Água", kind: "expense")
    tx(description: "Conta classificada", category: category)
    tx(description: "Compra solta na loja")

    get workspace_financial_transactions_path(@workspace, foco: "no_category")

    assert_select "section[aria-label=Análise] h2", "Sem categoria"
    assert_match "Compra solta na loja", response.body
    assert_no_match "Conta classificada", response.body
  end

  test "foco desconhecido é ignorado" do
    tx(description: "Qualquer coisa")

    get workspace_financial_transactions_path(@workspace, foco: "destroy_all")

    assert_response :success
    assert_select "section[aria-label=Análise]", count: 0
    assert_match "Qualquer coisa", response.body
  end

  test "documentos filtrados pela situação" do
    @workspace.documents.new(source: "web", status: "review").save!(validate: false)

    get workspace_documents_path(@workspace, status: "review")
    assert_select "section[aria-label=Análise] h2", "Documentos para revisar"

    get workspace_documents_path(@workspace, status: "failed")
    assert_match "Nenhum documento nessa situação", response.body
  end

  test "cadastro de outro espaço não aparece na análise" do
    other = Workspace.create!(name: "Outro", kind: "cpf", owner: @user)
    client = other.counterparties.create!(name: "Cliente Sigiloso", kind: "client")
    other.financial_transactions.create!(kind: "income", description: "Venda alheia", amount_cents: 999_00,
                                         origin: "manual", status: "confirmed", transacted_on: Date.current, counterparty: client)

    get workspace_financial_transactions_path(@workspace, foco: "client", counterparty_id: client.id)

    assert_response :success
    assert_no_match "Cliente Sigiloso", response.body
    assert_no_match "Venda alheia", response.body
  end

  test "abas: a pedida fica à vista e valor estranho volta ao resumo" do
    tx(description: "Venda", kind: "income")

    get workspace_dashboard_path(@workspace, aba: "saude")
    assert_select "#painel-saude:not([hidden])"
    assert_select "#painel-resumo[hidden]"

    get workspace_dashboard_path(@workspace, aba: "<script>")
    assert_select "#painel-resumo:not([hidden])"
    assert_select "a[role=tab][aria-selected=true]", /Resumo/
  end

  test "sem IA ligada não aparece o botão" do
    bill(description: "Boleto", due_on: Date.current - 1)

    get workspace_payables_path(@workspace, filter: "overdue")

    assert_no_match "Analisar com IA", response.body
  end

  test "análise por IA manda só números, mostra o texto e conta uma mensagem" do
    ai = FakeAi.new
    Aionis::Integrations.override(:ai, ai)
    client = @workspace.counterparties.create!(name: "Maria Segredo", kind: "client")
    bill(description: "Fiado da Maria Segredo", kind: "income", due_on: Date.current - 3, cents: 30_000)
      .update!(counterparty: client)

    get workspace_receivables_path(@workspace, filter: "overdue")
    assert_match "Analisar com IA", response.body

    assert_difference "BillingUsageEvent.count", 1 do
      assert_difference "AiInteraction.count", 1 do
        post workspace_analysis_path(@workspace), params: { foco: "overdue_receivables" }, as: :turbo_stream
      end
    end

    assert_response :success
    assert_match "Cobre o cliente hoje.", response.body
    assert_match "R$ 300,00", ai.prompts.first
    assert_no_match(/Maria|Segredo|Fiado/, ai.prompts.first)
  end

  test "análise da saúde não manda descrições" do
    ai = FakeAi.new
    Aionis::Integrations.override(:ai, ai)
    tx(description: "Venda", kind: "income", cents: 100_000)
    bill(description: "Dívida com o João", due_on: Date.current - 2)

    post workspace_analysis_path(@workspace), params: { foco: "saude" }, as: :turbo_stream

    assert_response :success
    assert_match "nota de saude", ai.prompts.first
    assert_no_match(/João|Dívida/, ai.prompts.first)
  end

  test "resposta da IA é exibida sem interpretar HTML" do
    Aionis::Integrations.override(:ai, FakeAi.new("<img src=x onerror=alert(1)> Cuidado."))
    bill(description: "Boleto", due_on: Date.current - 1)

    post workspace_analysis_path(@workspace), params: { foco: "overdue_payables" }, as: :turbo_stream

    assert_no_match "onerror", response.body
  end

  test "quem não é do espaço não pede análise dele" do
    Aionis::Integrations.override(:ai, FakeAi.new)
    stranger = User.create!(name: "Estranho", email: "x_#{SecureRandom.hex(4)}@aionis.test", password: "senha1234")
    sign_in stranger

    assert_no_difference "AiInteraction.count" do
      post workspace_analysis_path(@workspace), params: { foco: "saude" }, as: :turbo_stream
    end
    assert_not_equal 200, response.status
  end
end
