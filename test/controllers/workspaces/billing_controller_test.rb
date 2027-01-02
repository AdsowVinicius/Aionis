require "test_helper"
require_relative "../../support/billing_helpers"

# Caminho completo da compra pelo site, com o Mercado Pago de mentira.
class Workspaces::BillingControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  include BillingHelpers

  setup do
    create_plans!
    enable_billing!
  end

  teardown { Aionis::Integrations.reset! }

  def owner_with_workspace(kind: "mei")
    @user = create_user!
    @workspace = Workspace.create!(name: "Loja", kind: kind, owner: @user)
    sign_in @user
  end

  test "do cadastro na página de vendas até a assinatura paga" do
    get new_user_registration_path(plan: "mei", email: "novo@t.test")
    assert_response :success
    post user_registration_path, params: { user: { name: "Novo", email: "novo@t.test", terms_of_service: "1",
                                                   password: "senha1234", password_confirmation: "senha1234" } }
    post workspaces_path, params: { workspace: { name: "Minha loja", kind: "mei" } }
    workspace = User.find_by!(email: "novo@t.test").workspaces.first
    assert_redirected_to workspace_billing_path(workspace, plan: "mei")

    follow_redirect!
    assert_select "h3", "Aionis MEI"
    assert_includes response.body, "R$ 49,90"
    assert_includes response.body, "14 dias restantes"

    post checkout_workspace_billing_path(workspace),
         params: { plan: "mei", method_kind: "card", payer_email: "novo@t.test", accept_terms: "1" }
    checkout = workspace.billing_checkouts.last
    assert_redirected_to "https://mp.test/#{checkout.provider_id}"
    assert User.find_by!(email: "novo@t.test").terms_accepted_at

    # Volta do Mercado Pago depois de autorizar o cartão.
    @mp.authorize!(checkout.provider_id)
    get workspace_billing_path(workspace, preapproval_id: checkout.provider_id)
    assert_response :success
    assert workspace.reload.subscription.active?
    assert_includes response.body, "próxima cobrança"
  end

  test "cadastro sem plano clicado também termina na escolha do plano e do pagamento" do
    post user_registration_path, params: { user: { name: "Novo", email: "semplano@t.test", terms_of_service: "1",
                                                   password: "senha1234", password_confirmation: "senha1234" } }
    post workspaces_path, params: { workspace: { name: "Minha loja", kind: "cpf" } }
    workspace = User.find_by!(email: "semplano@t.test").workspaces.first
    assert_redirected_to workspace_billing_path(workspace, plan: "cpf")

    follow_redirect!
    assert_select "button", text: "Pagar um mês com Pix ou boleto", minimum: 1
    assert_select "a[href=?]", workspace_dashboard_path(workspace), text: "Continuar no teste grátis"

    get workspace_dashboard_path(workspace)
    assert_select "a[href=?]", workspace_billing_path(workspace, plan: "cpf"), text: "Escolher plano e pagar"
  end

  test "sem aceitar os termos não há cobrança" do
    owner_with_workspace

    post checkout_workspace_billing_path(@workspace), params: { plan: "mei", method_kind: "card", payer_email: "a@t.test" }

    assert_redirected_to workspace_billing_path(@workspace, plan: "mei")
    assert_empty @workspace.billing_checkouts
  end

  test "pix confirmado na volta libera o plano e aparece no histórico" do
    owner_with_workspace(kind: "cpf")
    post checkout_workspace_billing_path(@workspace),
         params: { plan: "cpf", method_kind: "pix", payer_email: "a@t.test", accept_terms: "1" }
    checkout = @workspace.billing_checkouts.last
    @mp.pay!(checkout.reference, payment_id: "777", amount: 19.9)

    get workspace_billing_path(@workspace, payment_id: "777")

    assert_equal "cpf", @workspace.reload.subscription.plan.slug
    assert_select "td", "Aionis CPF"
  end

  test "cancelar pela conta" do
    owner_with_workspace
    post checkout_workspace_billing_path(@workspace),
         params: { plan: "mei", method_kind: "card", payer_email: "a@t.test", accept_terms: "1" }
    checkout = @workspace.billing_checkouts.last
    @mp.authorize!(checkout.provider_id)
    Aionis::Billing::Sync.subscription(checkout.provider_id)

    post cancel_workspace_billing_path(@workspace)

    assert @workspace.reload.subscription.canceled?
  end

  test "só o dono mexe na cobrança" do
    owner_with_workspace
    member = create_user!("membro")
    @workspace.workspace_users.create!(user: member, role: "member")
    sign_in member

    get workspace_billing_path(@workspace)

    assert_redirected_to workspace_dashboard_path(@workspace)
  end

  test "outro usuário não vê a cobrança de um workspace alheio" do
    owner_with_workspace
    sign_in create_user!("intruso")

    get workspace_billing_path(@workspace)

    assert_includes [ 302, 403, 404 ], response.status
    refute_includes response.body, "Aionis MEI"
  end

  test "sem Mercado Pago configurado a tela avisa que é beta e nada é cobrado" do
    Aionis::Integrations.reset!
    owner_with_workspace

    get workspace_billing_path(@workspace)

    assert_includes response.body, "Beta aberto"
    refute_includes response.body, "Assinar no cartão"
  end

  test "com o teste vencido o envio de documento e o chat param, o lançamento manual não" do
    owner_with_workspace
    Aionis::Billing::Trial.ensure!(@workspace)

    travel 15.days do
      sign_in @user
      assert_no_difference "Document.count" do
        post workspace_documents_path(@workspace), params: { document: { notes: "x" } }
      end
      assert_redirected_to workspace_billing_path(@workspace)

      assert_no_difference "AgentMessage.count" do
        post workspace_chat_path(@workspace), params: { message: "quanto gastei?" }
      end
      assert_redirected_to workspace_billing_path(@workspace)

      assert_difference "FinancialTransaction.count" do
        post workspace_financial_transactions_path(@workspace), params: {
          financial_transaction: { kind: "expense", description: "Gelo", amount_brl: "10,00", status: "pending" }
        }
      end
    end
  end

  test "ler o mesmo documento de novo gasta cota e clique repetido não abre outra leitura" do
    owner_with_workspace
    Aionis::Billing::Trial.ensure!(@workspace)
    document = @workspace.documents.new(source: "web", status: "processed")
    document.save!(validate: false)
    document.document_extractions.create!(workspace: @workspace)

    assert_difference "BillingUsageEvent.count", 1 do
      assert_enqueued_jobs 1, only: ProcessDocumentJob do
        post trigger_workspace_document_path(@workspace, document)
        post trigger_workspace_document_path(@workspace, document)
      end
    end
  end

  test "membro não apaga o espaço do dono" do
    owner_with_workspace
    member = create_user!("membro")
    @workspace.workspace_users.create!(user: member, role: "member")
    sign_in member

    assert_no_difference "Workspace.count" do
      delete workspace_path(@workspace)
    end
  end

  test "baixa os lançamentos em CSV sem deixar fórmula passar" do
    owner_with_workspace
    @workspace.financial_transactions.create!(kind: "expense", description: "=HIPERLINK(\"x\")",
                                              amount_cents: 1234, origin: "manual", transacted_on: Date.current)

    get workspace_financial_transactions_path(@workspace, format: :csv)

    assert_response :success
    assert_equal "text/csv", response.media_type
    assert_includes response.body, "\"'=HIPERLINK(\"\"x\"\")\""
    assert_includes response.body, "12,34"
  end

  test "termos de uso são públicos" do
    get terms_path

    assert_response :success
    assert_includes response.body, "59.619.431/0001-83"
  end

  test "a tela mostra os planos do perfil e guarda os maiores recolhidos" do
    owner_with_workspace

    get workspace_billing_path(@workspace)

    assert_select "h3", "Aionis MEI"
    assert_select "h3", "Aionis MEI Plus"
    assert_select "details h3", "Aionis Empresa"
    assert_select "details h3", "Aionis Empresa Plus"
    assert_select "h3", { text: "Aionis CPF", count: 0 }
  end

  test "plano escolhido que não serve para o perfil dá lugar ao do perfil" do
    get new_user_registration_path(plan: "cpf", email: "firma@t.test")
    post user_registration_path, params: { user: { name: "Firma", email: "firma@t.test", terms_of_service: "1",
                                                   password: "senha1234", password_confirmation: "senha1234" } }
    get new_workspace_path
    assert_select "select[name='workspace[kind]'] option[selected][value=cpf]"

    post workspaces_path, params: { workspace: { name: "Firma", kind: "empresa" } }

    workspace = User.find_by!(email: "firma@t.test").workspaces.first
    assert_redirected_to workspace_billing_path(workspace, plan: "empresa")
  end

  test "menu lista os outros espaços e o plano limita a criação" do
    owner_with_workspace
    Aionis::Billing::Trial.ensure!(@workspace)

    get workspace_dashboard_path(@workspace)
    assert_select "aside a[href=?]", new_workspace_path, text: /Adicionar espaço/

    post workspaces_path, params: { workspace: { name: "Casa", kind: "cpf" } }
    second = @user.workspaces.find_by!(name: "Casa")
    assert_redirected_to workspace_dashboard_path(second)

    get workspace_dashboard_path(@workspace)
    assert_select "aside a[href=?]", workspace_dashboard_path(second), text: /Casa/
    assert_select "aside a[href=?]", new_workspace_path, count: 0

    get workspace_billing_path(second)
    assert_select "h2", "Incluído no plano de Loja"
    assert_select "button", text: "Pagar um mês com Pix ou boleto", count: 0

    assert_no_difference -> { Workspace.count } do
      post workspaces_path, params: { workspace: { name: "Terceiro", kind: "cpf" } }
    end
    assert_redirected_to workspace_billing_path(@workspace)
    assert_match "Seu plano inclui 2 espaços", flash[:alert]
  end
end
