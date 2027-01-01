require "test_helper"

# Envio, leitura, revisão e confirmação de uma NFS-e pelo portal.
class NfseDocumentFlowTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  NFSE = Rails.root.join("test/fixtures/files/sample_nfse.xml")

  setup do
    user = User.create!(name: "Fluxo", email: "fluxo_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS Fluxo", kind: "empresa", owner: user)
    sign_in user
  end

  def upload_and_read
    post workspace_documents_path(@workspace), params: {
      document: { file: Rack::Test::UploadedFile.new(NFSE, "text/xml") }
    }
    document = @workspace.documents.order(:id).last
    assert_redirected_to workspace_document_path(@workspace, document)
    perform_enqueued_jobs { post trigger_workspace_document_path(@workspace, document) }
    document.reload
  end

  test "NFS-e enviada é lida, revisada e confirmada" do
    document = upload_and_read
    assert_equal "review", document.status

    get workspace_document_path(@workspace, document)
    assert_response :success
    assert_match "NFS-e 45", response.body

    get review_workspace_document_path(@workspace, document)
    assert_response :success
    assert_match(/R\$[[:space:]]+1\.425,00/, response.body)

    post confirm_workspace_document_path(@workspace, document)
    transaction = @workspace.financial_transactions.order(:id).last
    assert_redirected_to workspace_financial_transaction_path(@workspace, transaction)

    follow_redirect!
    assert_match "informado no documento", response.body
    assert_match(/R\$[[:space:]]+132,00/, response.body)
    assert_match(/R\$[[:space:]]+1\.558,50/, response.body)

    get workspace_financial_transactions_path(@workspace, format: :csv)
    assert_match "Total com IBS/CBS (R$) - informado no documento", response.body.dup.force_encoding("UTF-8")
  end

  test "editar antes de criar também guarda os valores do documento" do
    document = upload_and_read

    post workspace_financial_transactions_path(@workspace), params: {
      financial_transaction: {
        kind: "expense", description: "Suporte", amount_brl: "1425,00", status: "confirmed",
        document_id: document.id, reported_ibs_cents: 999_999
      }
    }

    transaction = @workspace.financial_transactions.order(:id).last
    # O que vale é o documento, não o que vier no formulário.
    assert_equal 150, transaction.reported_ibs_cents
  end

  test "lançamento sem documento não mostra IBS/CBS" do
    transaction = @workspace.financial_transactions.create!(
      kind: "expense", description: "Padaria", amount_cents: 500, origin: "manual"
    )

    get workspace_financial_transaction_path(@workspace, transaction)

    assert_response :success
    assert_no_match(/informado no documento/, response.body)
  end
end
