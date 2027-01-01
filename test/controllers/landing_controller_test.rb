require "test_helper"

class LandingControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  test "root renderiza a landing sem autenticação" do
    get root_path
    assert_response :success
    assert_match(/PREÇO DE FUNDADOR/, response.body)
    assert_match(/Manda no WhatsApp/, response.body)
  end

  test "com WhatsApp e IA fora do ar, a página avisa em vez de prometer" do
    ServiceCheck.create!(name: "whatsapp", ok: false, checked_at: Time.current)
    ServiceCheck.create!(name: "ai", ok: false, checked_at: Time.current)

    get root_path

    assert_response :success
    assert_match "Envio pelo WhatsApp em ativação", response.body
    assert_match "Assistente IA (em ativação)", response.body
    assert_no_match(/Manda no WhatsApp/, response.body)
    assert_no_match(/A IA organiza/, response.body)
  end

  # Só entra na página o que o app faz; depoimento, só de cliente real.
  test "não anuncia o que o app não faz nem publica depoimento inventado" do
    get root_path
    [ "Camila A.", "Rodrigo S.", "Marina C.", "Relatórios para contador", "Multiusuário",
      "Resumos mensais", "WhatsApp + e-mail", "no WhatsApp ou e-mail", "Garantia", "API e BI",
      # números sem fonte
      "R$ 380", "R$ 400", "6h/mês", "6h por mês", "2 a 3 contas", "0h digitando" ].each do |promessa|
      refute_includes response.body, promessa
    end
    assert_select "a[href='#']", count: 0
    assert_select "a[href=?]", "mailto:contato@aionissolutions.com.br"
  end

  test "preços e limites são os do app, sem taxa de implantação" do
    get root_path
    [ "50 documentos/mês", "120 documentos/mês", "150 documentos/mês", "350 documentos/mês", "500 documentos/mês", "1.200 documentos/mês",
      "150 mensagens ao assistente/mês", "300 mensagens ao assistente/mês", "400 mensagens ao assistente/mês",
      "800 mensagens ao assistente/mês", "900 mensagens ao assistente/mês", "1.600 mensagens ao assistente/mês" ].each do |limite|
      assert_select "li span", { text: limite, count: 1 }, limite
    end
    plans = YAML.load_file(Rails.root.join("config/aionis/plans.yml"))
    assert_includes response.body, "R$ 19,90"
    assert_includes response.body, "R$ 49,90"
    assert_includes response.body, "R$ 59,90"
    assert_equal 1990, plans["cpf"]["founder_price_cents"]
    assert_select "p", { text: "Sem taxa de implantação", count: 6 }
    [ "R$ 39,90", "R$ 89,90", "R$ 119,90", "R$ 199,90" ].each { |preco| assert_includes response.body, preco }
    refute_includes response.body, "R$ 497" # Gestão não é vendido pela internet
    %w[cpf cpf_plus mei mei_plus empresa empresa_plus].each do |slug|
      assert_select "a[href=?]", new_user_registration_path(plan: slug), minimum: 1
    end
    assert_select "input[name=perfil][type=radio]", count: 3
    refute_includes response.body, "ilimitado"
    refute_includes response.body, "pra sempre"
    assert_select "a[href=?]", new_user_registration_path(plan: "mei"), minimum: 1
    assert_select "a[href=?]", terms_path
  end

  test "vagas de fundador contam só quem pagou o preço de fundador" do
    get root_path
    assert_includes response.body, ">50</b>"

    user = User.create!(name: "L", email: "land_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    workspace = Workspace.create!(name: "WS1", kind: "mei", owner: user)
    plan = Plan.create!(name: "P", slug: "p-#{SecureRandom.hex(4)}", monthly_price_cents: 5990)
    workspace.create_subscription!(plan: plan, status: "active", founder_until: 1.year.from_now)

    get root_path
    assert_includes response.body, ">49</b>"
  end

  test "formulários de captura apontam para o cadastro Devise" do
    get root_path
    assert_select "form[action=?][method=get]", new_user_registration_path, count: 2 do
      assert_select "input[type=email][name=email]"
    end
  end

  test "SEO: title, meta description e Open Graph presentes" do
    get root_path
    assert_select "title", /Aionis/
    assert_select "meta[name=description]"
    assert_select "meta[property='og:title']"
    assert_select "meta[property='og:description']"
    assert_select "meta[property='og:image']"
  end

  test "não usa CDN de Tailwind nem de Lucide" do
    get root_path
    refute_includes response.body, "cdn.tailwindcss.com"
    refute_includes response.body, "unpkg.com"
    assert_match(/lucide\.min[^"]*\.js/, response.body) # vendorado via Propshaft
  end

  test "usuário logado no root NÃO vê a landing (rota authenticated intercepta)" do
    user = User.create!(name: "L2", email: "land2_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    sign_in user
    get root_path
    # dashboard#index responde (ou redireciona p/ criar workspace) — nunca a landing
    assert_includes [200, 302], response.status
    refute_match(/PREÇO DE FUNDADOR/, response.body.to_s)
  end

  test "cadastro Devise pré-preenche o e-mail vindo da landing" do
    get new_user_registration_path(email: "lead@exemplo.com")
    assert_response :success
    assert_select "input[name='user[email]'][value='lead@exemplo.com']"
  end
end
