require "test_helper"

class TenantAndWhatsappFlowTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(name: "F", email: "flow_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "Minha", kind: "empresa", owner: @user)
    other = User.create!(name: "O", email: "other_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @theirs = Workspace.create!(name: "Outra", kind: "empresa", owner: other)
    sign_in @user
  end

  test "categoria do sistema não mostra lançamentos nem subcategorias de outras empresas" do
    global = Category.create!(name: "Global teste", kind: "expense")
    @theirs.categories.create!(name: "Subcategoria alheia", kind: "expense", parent: global)
    @theirs.financial_transactions.create!(kind: "expense", origin: "manual", status: "pending",
                                           description: "Segredo alheio", amount_cents: 999, category: global)

    get workspace_category_path(@workspace, global)
    assert_response :success
    assert_no_match "Segredo alheio", response.body
    assert_no_match "Subcategoria alheia", response.body

    get workspace_categories_path(@workspace)
    assert_response :success
  end

  test "salvar o número leva à tela do WhatsApp com o código e o link" do
    patch workspace_path(@workspace), params: { workspace: { whatsapp_number: "11 92222-3333" } }
    assert_redirected_to workspace_whatsapp_channels_path(@workspace)

    follow_redirect!
    assert_match "AIONIS #{@workspace.reload.whatsapp_verification_code}", response.body
    assert_match "https://wa.me/5511925647469", response.body
    assert_match "92564-7469", response.body
  end

  test "código vencido pode ser gerado de novo" do
    @workspace.update!(whatsapp_number: "5511922223333")

    travel 31.minutes do
      sign_in @user
      get workspace_whatsapp_channels_path(@workspace)
      assert_match "Gerar código", response.body

      post verification_code_workspace_whatsapp_channels_path(@workspace)
      assert @workspace.reload.whatsapp_code_active?
    end
  end
end
