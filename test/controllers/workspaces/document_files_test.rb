require "test_helper"

# O arquivo enviado só abre para quem tem acesso ao espaço.
class Workspaces::DocumentFilesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(name: "Dono", email: "file_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "Meu", kind: "empresa", owner: @user)
    @intruder = User.create!(name: "Outro", email: "spy_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @theirs = Workspace.create!(name: "Dele", kind: "empresa", owner: @intruder)
    @document = attach(@workspace, "sample.pdf", "application/pdf")
  end

  def attach(workspace, fixture, type)
    document = workspace.documents.new(source: "web", status: "pending")
    document.file.attach(io: File.open(Rails.root.join("test/fixtures/files", fixture)),
                         filename: fixture, content_type: type)
    document.save!
    document
  end

  test "o dono abre o PDF no navegador e baixa quando pede" do
    sign_in @user

    get file_workspace_document_path(@workspace, @document)
    assert_response :success
    assert_equal File.binread(Rails.root.join("test/fixtures/files/sample.pdf")), response.body.b
    assert_equal "application/pdf", response.media_type
    assert_match "inline", response.headers["Content-Disposition"]
    assert_match "private", response.headers["Cache-Control"]

    get file_workspace_document_path(@workspace, @document, disposition: "attachment")
    assert_match "attachment", response.headers["Content-Disposition"]
  end

  test "XML nunca abre no navegador" do
    xml = attach(@workspace, "sample_nfe.xml", "text/xml")
    sign_in @user

    get file_workspace_document_path(@workspace, xml)

    assert_response :success
    assert_match "attachment", response.headers["Content-Disposition"]
  end

  test "outro usuário recebe 404" do
    sign_in @intruder

    get file_workspace_document_path(@workspace, @document)
    assert_response :not_found

    # Nem trocando o espaço da URL pelo dele.
    sign_in @intruder # o 404 levanta exceção e o teste perde a sessão
    get file_workspace_document_path(@theirs, @document)
    assert_response :not_found
  end

  test "sem login não há arquivo" do
    get file_workspace_document_path(@workspace, @document)

    assert_redirected_to new_user_session_path
  end

  test "as rotas públicas do Active Storage não existem" do
    blob = @document.file.blob

    get "/rails/active_storage/blobs/redirect/#{blob.signed_id}/sample.pdf"
    assert_response :not_found
    get "/rails/active_storage/blobs/proxy/#{blob.signed_id}/sample.pdf"
    assert_response :not_found
    post "/rails/active_storage/direct_uploads", params: { blob: { filename: "a" } }
    assert_response :not_found
    assert_not Rails.application.routes.url_helpers.respond_to?(:rails_blob_path)
  end

  test "as telas usam a rota protegida" do
    image = attach(@workspace, "sample.png", "image/png")
    image.document_extractions.create!(workspace: @workspace, status: "extracted", confidence_score: 90,
                                       suggested_transaction_data: { "amount_cents" => 100, "kind" => "expense" })
    sign_in @user

    [ workspace_documents_path(@workspace), workspace_document_path(@workspace, image),
      workspace_document_path(@workspace, @document), review_workspace_document_path(@workspace, image) ].each do |page|
      get page
      assert_response :success
      assert_no_match "/rails/active_storage", response.body
      assert_match %r{/documents/\d+/file}, response.body
    end
  end
end
