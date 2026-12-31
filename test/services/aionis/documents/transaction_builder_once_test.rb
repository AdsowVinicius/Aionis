require "test_helper"

class Aionis::Documents::TransactionBuilderOnceTest < ActiveSupport::TestCase
  setup do
    user = User.create!(name: "O", email: "once_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "empresa", owner: user)
    @document = @workspace.documents.new(source: "web", status: "processed")
    @document.file.attach(io: StringIO.new("%PDF-1.4"), filename: "n.pdf", content_type: "application/pdf")
    @document.save!
    @document.document_extractions.create!(
      workspace: @workspace, status: "extracted", confidence_score: 90,
      suggested_transaction_data: { "amount_cents" => 1000, "kind" => "expense", "description" => "Nota" }
    )
  end

  def save_once = Aionis::Documents::TransactionBuilder.new(@document.reload).save_once(status: "confirmed")

  test "confirmar duas vezes cria um lançamento só" do
    first  = save_once
    second = nil

    assert_no_difference -> { FinancialTransaction.count } do
      second = save_once
    end
    assert first.created
    assert_not second.created
    assert_equal first.transaction, second.transaction
  end

  test "o banco recusa um segundo lançamento do mesmo documento" do
    tx = save_once.transaction
    copy = tx.dup

    assert_not copy.valid?
    assert_raises(ActiveRecord::RecordNotUnique) { copy.save!(validate: false) }
  end

  test "cancelado o primeiro, dá para lançar de novo" do
    save_once.transaction.update!(status: "cancelled")

    assert save_once.created
  end
end
