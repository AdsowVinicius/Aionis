require "test_helper"

# Ajuda no layout logado; o atalho do painel só para o dono.
class TopbarLinksTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(name: "Ana", email: "ana@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "Loja", kind: "mei", owner: @user)
    sign_in @user
  end

  test "ajuda mostra o e-mail e o WhatsApp de suporte" do
    get workspace_dashboard_path(@workspace)

    assert_select "header summary", "Ajuda"
    assert_select "header a[href=?]", "mailto:#{Aionis::Support.email}"
    assert_select "header a[href=?]", Aionis::Support.whatsapp_url
    assert_select "header a[href=?]", "/admin", count: 0
  end

  test "ajuda aparece mesmo fora de um espaço" do
    get workspaces_path

    assert_select "header summary", "Ajuda"
  end

  test "admin vê o atalho do painel do dono" do
    @user.update!(admin: true)

    get workspace_dashboard_path(@workspace)

    assert_select "header a[href=?]", "/admin", "Painel do dono"
  end
end
