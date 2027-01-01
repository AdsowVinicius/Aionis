require "test_helper"

class Workspaces::DataExportsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(name: "Dono", email: "exp_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "Minha loja", kind: "empresa", owner: @user, whatsapp_number: "11 98888-7777")
    other = User.create!(name: "Outro", email: "exp2_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @theirs = Workspace.create!(name: "Alheia", kind: "empresa", owner: other)
    seed(@workspace, "Meu")
    seed(@theirs, "Alheio")
  end

  def seed(workspace, label)
    category = workspace.categories.create!(name: "Categoria #{label}", kind: "expense")
    counterparty = workspace.counterparties.create!(name: "Fornecedor #{label}", kind: "supplier")
    workspace.financial_transactions.create!(kind: "expense", origin: "manual", status: "pending",
                                             description: "Compra #{label}", amount_cents: 12_050,
                                             category: category, counterparty: counterparty)
    document = workspace.documents.new(source: "web", status: "pending", notes: "Nota #{label}")
    document.file.attach(io: File.open(Rails.root.join("test/fixtures/files/sample.pdf")),
                         filename: "#{label}.pdf", content_type: "application/pdf")
    document.save!
    channel = WorkspaceChannel.provision(workspace, provider: "meta_cloud")
    channel.incoming_messages.create!(workspace: workspace, wa_message_id: "w-#{label}", kind: "text",
                                      text: "Recebida #{label}", payload: { "raw" => "payload-bruto" })
    channel.outgoing_messages.create!(workspace: workspace, to_number: "5511", body: "Enviada #{label}")
    workspace.agent_messages.create!(channel: "portal", role: "user", content: "Pergunta #{label}")
    workspace.workspace_memories.create!(key: "k", value: "Memória #{label}")
  end

  test "o dono baixa os dados do próprio espaço, e só dele" do
    sign_in @user

    get workspace_data_export_path(@workspace)

    assert_response :success
    assert_match "attachment", response.headers["Content-Disposition"]
    data = JSON.parse(response.body)
    assert_equal "Compra Meu", data.dig("lancamentos", 0, "descricao")
    assert_equal "120.50", data.dig("lancamentos", 0, "valor")
    assert_equal "Fornecedor Meu", data.dig("fornecedores_clientes", 0, "nome")
    assert_nil data.dig("fornecedores_clientes", 0, "cpf_cnpj")
    assert_equal "Categoria Meu", data.dig("categorias", 0, "nome")
    assert_equal "Meu.pdf", data.dig("documentos", 0, "arquivo")
    assert_equal "Recebida Meu", data.dig("mensagens", "whatsapp_recebidas", 0, "texto")
    assert_equal "Enviada Meu", data.dig("mensagens", "whatsapp_enviadas", 0, "texto")
    assert_equal "Pergunta Meu", data.dig("mensagens", "assistente", 0, "texto")
    assert_equal "Memória Meu", data.dig("memoria_do_assistente", 0, "informacao")

    assert_no_match "Alheio", response.body
    assert_no_match "payload-bruto", response.body
    assert_no_match @workspace.whatsapp_verification_code, response.body.scan(/"[^"]*"/).join
    assert AuditLog.where(workspace_id: @workspace.id, action: "export", user_id: @user.id).exists?
  end

  test "quem não é do espaço não baixa nada" do
    sign_in @user

    get workspace_data_export_path(@theirs)

    assert_redirected_to workspaces_path
    assert_no_match "Alheio", response.body
  end

  test "membro que não é dono não baixa o pacote" do
    member = User.create!(name: "Membro", email: "mem_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace.workspace_users.create!(user: member, role: "member")
    sign_in member

    get workspace_data_export_path(@workspace)
    assert_redirected_to workspace_settings_path(@workspace)

    get workspace_settings_path(@workspace)
    assert_select "a[href=?]", workspace_data_export_path(@workspace), count: 0
  end

  test "Configurações mostra o botão para o dono" do
    sign_in @user

    get workspace_settings_path(@workspace)

    assert_select "a[href=?]", workspace_data_export_path(@workspace)
    assert_select "a[href=?]", edit_user_registration_path, minimum: 1
  end
end
