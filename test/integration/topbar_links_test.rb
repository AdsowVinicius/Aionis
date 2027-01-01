require "test_helper"

# Ajuda no layout logado; o atalho do painel só para o dono.
class TopbarLinksTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(name: "Ana", email: "ana@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "Loja", kind: "mei", owner: @user)
    sign_in @user
  end

  test "ajuda mostra o e-mail de suporte, sem mandar o cliente para o robô" do
    get workspace_dashboard_path(@workspace)

    assert_select "header summary", "Ajuda"
    assert_select "header a[href=?]", "mailto:#{Aionis::Support.email}"
    assert_select "header a[href^=?]", "https://wa.me/", count: 0
    assert_select "header a[href=?]", "/admin", count: 0
  end

  test "com um número de atendimento configurado, ele aparece na ajuda" do
    Aionis::Support.config["support_whatsapp"] = "+55 12 90000-0000"

    get workspace_dashboard_path(@workspace)

    assert_select "header a[href=?]", "https://wa.me/5512900000000"
  ensure
    Aionis::Support.config["support_whatsapp"] = ""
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
