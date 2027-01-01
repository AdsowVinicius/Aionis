require "test_helper"

class Workspaces::GuideControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(name: "Guia", email: "guia_#{SecureRandom.hex(4)}@aionis.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS Guia", kind: "mei", owner: @user)
    sign_in @user
  end

  test "primeiro acesso mostra o passo a passo, e só até ser fechado" do
    get workspace_dashboard_path(@workspace)
    assert_select "dialog[data-controller=tour]"

    patch seen_workspace_guide_path(@workspace)
    assert_redirected_to workspace_dashboard_path(@workspace)

    get workspace_dashboard_path(@workspace)
    assert_select "dialog[data-controller=tour]", false
  end

  test "terminar o passo a passo leva ao envio da primeira nota" do
    patch seen_workspace_guide_path(@workspace, start: "document")

    assert_redirected_to new_workspace_document_path(@workspace)
    assert @user.reload.guide_seen_at
  end

  test "primeiros passos marcam o que já foi feito e podem ser ocultados" do
    @workspace.financial_transactions.create!(kind: "expense", description: "Luz", amount_cents: 100,
      origin: "manual", status: "confirmed", transacted_on: Date.current)

    get workspace_dashboard_path(@workspace)
    assert_select "h2", text: /Primeiros passos\s+1 de 5/

    patch hide_checklist_workspace_guide_path(@workspace)
    get workspace_dashboard_path(@workspace)
    assert_select "h2", text: /Primeiros passos/, count: 0
  end

  test "página Como usar explica cada menu" do
    get workspace_guide_path(@workspace)

    assert_response :success
    assert_select "section h2", text: "Enviar documento"
    assert_select "section h2", text: "Plano e pagamento"
  end

  test "não abre o guia de outra pessoa" do
    other = User.create!(name: "Outro", email: "outro_#{SecureRandom.hex(4)}@aionis.test", password: "senha1234")
    theirs = Workspace.create!(name: "Alheio", kind: "mei", owner: other)

    get workspace_guide_path(theirs)

    assert_not_equal 200, response.status
  end
end
