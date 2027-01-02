require "test_helper"

# O que o contador vê e, principalmente, o que ele não consegue fazer.
class Accountant::ReadOnlyAccessTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @owner = user("Dono")
    @workspace = Workspace.create!(name: "Padaria", kind: "empresa", owner: @owner)
    @theirs = Workspace.create!(name: "Oficina Alheia", kind: "empresa", owner: user("Outro"))
    @entry, @document = seed(@workspace, "Farinha")
    @their_entry, @their_document = seed(@theirs, "Segredo")
    @accountant = user("Contadora")
    @access = @workspace.accountant_accesses.create!(email: @accountant.email)
    @access.accept(@accountant)
    @access.approve!
    sign_in @accountant
  end

  def user(name) = User.create!(name: name, email: "#{SecureRandom.hex(4)}@t.test", password: "senha1234")

  def seed(workspace, label)
    supplier = workspace.counterparties.create!(name: "Fornecedor #{label}", kind: "supplier")
    document = workspace.documents.new(source: "web", status: "review", notes: label)
    document.file.attach(io: File.open(Rails.root.join("test/fixtures/files/sample.pdf")),
                         filename: "#{label}.pdf", content_type: "application/pdf")
    document.save!
    document.document_extractions.create!(workspace: workspace, status: "extracted", confidence_score: 90,
                                          suggested_transaction_data: { "amount_cents" => 12_050, "transacted_on" => "data ruim",
                                                                        "counterparty_name_snapshot" => "Fornecedor #{label}" })
    entry = workspace.financial_transactions.create!(kind: "expense", origin: "manual", status: "confirmed", description: "Compra #{label}",
                                                     amount_cents: 12_050, transacted_on: Date.current, counterparty: supplier, document: document)
    workspace.financial_transactions.create!(kind: "income", origin: "manual", status: "confirmed", description: "=Venda #{label}",
                                             amount_cents: 50_000, transacted_on: Date.current)
    workspace.financial_transactions.create!(kind: "expense", origin: "manual", status: "pending", description: "Aluguel #{label}",
                                             amount_cents: 90_000, settlement_status: "open", due_on: 3.days.ago)
    [ entry, document ]
  end

  def pages(workspace, document)
    [ accountant_workspace_path(workspace), accountant_workspace_financial_transactions_path(workspace),
      accountant_workspace_financial_transactions_path(workspace, format: :csv), accountant_workspace_bills_path(workspace),
      accountant_workspace_documents_path(workspace), accountant_workspace_document_path(workspace, document),
      file_accountant_workspace_document_path(workspace, document) ]
  end

  # Tudo o que pertence ao cliente, menos o registro de uso do próprio contador.
  def snapshot(workspace)
    ActiveRecord::Base.connection.data_sources.sort.filter_map do |table|
      next if %w[audit_logs accountant_accesses].include?(table)

      columns = ActiveRecord::Base.connection.columns(table).map(&:name)
      key = table == "workspaces" ? "id" : "workspace_id"
      next unless columns.include?(key)

      [ table, ActiveRecord::Base.connection.select_all("SELECT * FROM #{table} WHERE #{key} = #{workspace.id} ORDER BY id").to_a ]
    end
  end

  test "vê as telas do cliente que convidou" do
    pages(@workspace, @document).each do |page|
      get page
      assert_response :success, page
      assert_no_match "Segredo", response.body
      assert_match "no-store", response.headers["Cache-Control"]
    end
  end

  test "nenhum endereço de outro cliente abre" do
    pages(@theirs, @their_document).each do |page|
      get page
      assert_redirected_to accountant_workspaces_path, page
    end

    # Documento de outro cliente pedido pelo endereço do cliente liberado.
    get accountant_workspace_document_path(@workspace, @their_document)
    assert_response :not_found
    get file_accountant_workspace_document_path(@workspace, @their_document)
    assert_response :not_found
  end

  test "a área do contador só tem consulta" do
    routes = Rails.application.routes.routes.select { |r| r.defaults[:controller].to_s.start_with?("accountant/") }

    assert_operator routes.size, :>=, 7
    assert_equal [ "GET" ], routes.map(&:verb).uniq
  end

  # Percorre todos os endereços do app, então tela criada depois já entra aqui.
  test "nenhuma tela ou ação do dono funciona para o contador" do
    ids = { "documents" => @document.id, "financial_transactions" => @entry.id, "accountant_accesses" => @access.id }
    routes = Rails.application.routes.routes.select { |r| r.path.spec.to_s.match?(%r{\A/workspaces/:(workspace_)?id}) }
    assert_operator routes.size, :>, 70
    before = snapshot(@workspace)

    assert_no_enqueued_jobs do
      routes.each do |route|
        name = route.defaults[:controller].split("/").last
        path = route.path.spec.to_s.delete_suffix("(.:format)").sub(":workspace_id", @workspace.id.to_s)
        path = path.sub(":id", (name == "workspaces" ? @workspace.id : ids.fetch(name, @entry.id)).to_s)

        process route.verb.downcase.to_sym, path, params: { workspace: { name: "Invadido" }, message: "oi" }

        where = "#{route.verb} #{path}"
        assert_includes [ 302, 404 ], response.status, where
        assert_redirected_to workspaces_path, where if response.status == 302
      end
    end

    assert_equal before, snapshot(@workspace)
    assert AccountantAccess.exists?(@access.id)
  end

  test "consultar não muda nada do cliente nem gasta o plano" do
    before = snapshot(@workspace)
    assert_no_enqueued_jobs { pages(@workspace, @document).each { |page| get page } }

    assert_equal before, snapshot(@workspace)
  end

  test "tirou o acesso, a próxima página já não abre" do
    get accountant_workspace_path(@workspace)
    assert_response :success
    @access.destroy!

    pages(@workspace, @document).each do |page|
      get page
      assert_redirected_to accountant_workspaces_path
    end
  end

  test "aceitou mas o dono não liberou: nada abre, e o contador não se libera sozinho" do
    @access.update!(approved_at: nil)

    pages(@workspace, @document).each do |page|
      get page
      assert_redirected_to accountant_workspaces_path, page
    end
    post approve_workspace_accountant_access_path(@workspace, @access)
    assert_redirected_to workspaces_path
    assert @access.reload.waiting?
  end

  test "convite não aceito não mostra nada, nem para quem já tem conta" do
    invited = user("Convidada")
    @theirs.accountant_accesses.create!(email: invited.email)
    sign_in invited

    get accountant_workspace_path(@theirs)
    assert_redirected_to accountant_workspaces_path
    follow_redirect!
    assert_no_match "Oficina Alheia", response.body
  end

  test "quem não entrou vai para o login" do
    sign_out @accountant
    pages(@workspace, @document).first(2).each do |page|
      get page
      assert_redirected_to new_user_session_path
    end
  end

  test "não mostra cobrança, assistente, WhatsApp nem botões de edição" do
    [ accountant_workspace_path(@workspace), accountant_workspace_document_path(@workspace, @document),
      accountant_workspace_financial_transactions_path(@workspace), accountant_workspace_bills_path(@workspace) ].each do |page|
      get page
      assert_select "a[href^='/workspaces/']", count: 0
      assert_select "form", count: 1 # só o de sair
      assert_select "form[action=?]", destroy_user_session_path
    end
  end

  test "os números do mês batem com os do painel do dono" do
    kpis = Aionis::Analytics::Kpis.call(@workspace)
    summary = Aionis::Analytics::MonthSummary.call(@workspace)

    assert_equal [ kpis.income_cents, kpis.expense_cents, kpis.balance_cents ],
                 [ summary.income_cents, summary.expense_cents, summary.balance_cents ]
    assert_equal [ 50_000, 12_050, 90_000, 1 ],
                 [ summary.income_cents, summary.expense_cents, summary.payables_cents, summary.overdue_payables_count ]
    assert_equal [ [ "Sem categoria", 12_050, 100.0 ] ], summary.categories
    assert_equal 0, summary.unread_documents_count, "documento com lançamento confirmado já foi conferido"
    @document.update!(status: "failed")
    assert_equal 1, Aionis::Analytics::MonthSummary.call(@workspace).unread_documents_count
  end

  test "a planilha segue o mês, traz vencimento e não deixa fórmula passar" do
    @workspace.financial_transactions.create!(kind: "expense", origin: "manual", status: "confirmed", description: "Antiga",
                                              amount_cents: 100, transacted_on: 3.months.ago)

    get accountant_workspace_financial_transactions_path(@workspace, format: :csv)
    csv = response.body.force_encoding("UTF-8")
    assert_match "Vencimento", csv
    assert_match %("'=Venda Farinha"), csv
    assert_no_match "Antiga", csv

    get accountant_workspace_financial_transactions_path(@workspace, format: :csv, mes: "tudo")
    assert_match "Antiga", response.body.force_encoding("UTF-8")
  end

  test "filtros com lixo não quebram" do
    [ "2027-13", "0000-00", "abc", "9999-01", "'; drop" ].each do |mes|
      get accountant_workspace_path(@workspace, mes: mes)
      assert_response :success
    end
    get accountant_workspace_bills_path(@workspace, tipo: "x", situacao: "y")
    assert_response :success
    %w[abertas vencidas baixadas].each do |situacao|
      get accountant_workspace_bills_path(@workspace, tipo: "receber", situacao: situacao)
      assert_response :success
    end
  end

  test "entrada e downloads ficam na auditoria do dono, sem repetir a cada clique" do
    assert_difference(-> { audit("Contador acessou o espaço") }, 1) { 3.times { get accountant_workspace_path(@workspace) } }
    get accountant_workspace_financial_transactions_path(@workspace, format: :csv, mes: "tudo")
    get file_accountant_workspace_document_path(@workspace, @document)
    assert_equal 1, audit("Contador baixou os lançamentos (tudo)")
    assert_equal 1, audit("Contador abriu o arquivo do documento ##{@document.id}")

    sign_in @owner
    get workspace_audit_logs_path(@workspace)
    assert_response :success
    assert_match "Acesso do contador", response.body
    assert_match "Contadora", response.body
  end

  def audit(reason) = AuditLog.where(workspace_id: @workspace.id, action: "accountant_access", user_id: @accountant.id, reason: reason).count

  test "contador que também tem espaço próprio acha as duas áreas" do
    mine = Workspace.create!(name: "Meu escritório", kind: "empresa", owner: @accountant)

    get workspace_dashboard_path(mine)
    assert_select "a[href=?]", accountant_workspaces_path
    get workspaces_path
    assert_select "main a[href=?]", accountant_workspaces_path
    get accountant_workspaces_path
    assert_select "a[href=?]", workspaces_path
  end

  test "XML baixa em vez de abrir no navegador" do
    document = @workspace.documents.new(source: "web", status: "processed")
    document.file.attach(io: File.open(Rails.root.join("test/fixtures/files/sample_nfe.xml")), filename: "n.xml", content_type: "text/xml")
    document.save!

    get file_accountant_workspace_document_path(@workspace, document)
    assert_match "attachment", response.headers["Content-Disposition"]
  end
end
