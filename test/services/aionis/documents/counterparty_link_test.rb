require "test_helper"

class Aionis::Documents::CounterpartyLinkTest < ActiveSupport::TestCase
  CNPJ_NUMBER    = "11.222.333/0001-81"
  LETTERS_NUMBER = "12.ABC.345/01DE-35"
  CPF_NUMBER     = "529.982.247-25"

  setup do
    @user = User.create!(name: "CL", email: "cl_#{SecureRandom.hex(4)}@aionis.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS CL", kind: "empresa", owner: @user)
  end

  def document_with(tax_id:, name: "Loja do Bairro", kind: "expense", processor: "tesseract", text: "RECIBO")
    doc = @workspace.documents.new(source: "web", status: "review")
    doc.save!(validate: false)
    doc.document_extractions.create!(
      workspace: @workspace, status: "extracted", confidence_score: 90,
      processor_name: processor, raw_text: text,
      suggested_transaction_data: {
        "kind" => kind, "description" => "Compra", "amount_cents" => 12_000,
        "counterparty_name_snapshot" => name, "counterparty_tax_id_snapshot" => tax_id
      }.compact
    )
    doc
  end

  def confirm(document)
    outcome = Aionis::Documents::TransactionBuilder.new(document).save_once(status: "confirmed")
    assert outcome.created, outcome.transaction&.errors&.full_messages&.to_sentence
    outcome.transaction.reload
  end

  test "cadastra o fornecedor do CNPJ lido e vincula lançamento e documento" do
    doc = document_with(tax_id: CNPJ_NUMBER, processor: "fiscal_xml_parser")
    tx  = nil

    assert_difference -> { @workspace.counterparties.count }, 1 do
      tx = confirm(doc)
    end

    cp = tx.counterparty
    assert_equal [ "Loja do Bairro", "supplier", CNPJ_NUMBER ], [ cp.name, cp.kind, cp.tax_id ]
    assert_equal [ "xml", "informed" ], [ cp.tax_id_source, cp.tax_id_status ]
    assert_equal cp.id, doc.reload.counterparty_id
  end

  test "receita cadastra cliente, e leitura por OCR marca a origem" do
    cp = confirm(document_with(tax_id: CNPJ_NUMBER, kind: "income")).counterparty

    assert_equal [ "client", "ocr" ], [ cp.kind, cp.tax_id_source ]
  end

  test "reaproveita o cadastro pelo número, mesmo gravado sem pontuação" do
    cp = @workspace.counterparties.create!(name: "Meu apelido", kind: "supplier", tax_id: "11222333000181")

    assert_no_difference -> { Counterparty.count } do
      assert_equal cp, confirm(document_with(tax_id: CNPJ_NUMBER)).counterparty
    end
    assert_equal [ "Meu apelido", "supplier" ], cp.reload.values_at(:name, :kind)
  end

  test "duas notas do mesmo número criam um cadastro só" do
    assert_difference -> { Counterparty.count }, 1 do
      first  = confirm(document_with(tax_id: CNPJ_NUMBER))
      second = confirm(document_with(tax_id: CNPJ_NUMBER, name: "LOJA DO BAIRRO LTDA"))
      assert_equal first.counterparty, second.counterparty
    end
  end

  test "fornecedor que vira cliente passa a ambos" do
    cp = @workspace.counterparties.create!(name: "Parceiro", kind: "supplier", tax_id: CNPJ_NUMBER)

    confirm(document_with(tax_id: CNPJ_NUMBER, kind: "income"))

    assert_equal "both", cp.reload.kind
  end

  test "CNPJ com letras cadastra e depois reaproveita" do
    assert_difference -> { Counterparty.count }, 1 do
      first  = confirm(document_with(tax_id: LETTERS_NUMBER))
      second = confirm(document_with(tax_id: "12abc34501de35"))
      assert_equal LETTERS_NUMBER, first.counterparty.tax_id
      assert_equal first.counterparty, second.counterparty
    end
  end

  test "sem CPF/CNPJ o lançamento fica como antes" do
    assert_no_difference -> { Counterparty.count } do
      tx = confirm(document_with(tax_id: nil))
      assert_nil tx.counterparty_id
      assert_equal "Loja do Bairro", tx.counterparty_name_snapshot
    end
  end

  test "número inválido não cadastra nem vincula" do
    @workspace.counterparties.create!(name: "Outro", kind: "supplier")

    assert_no_difference -> { Counterparty.count } do
      assert_nil confirm(document_with(tax_id: "11.222.333/0001-00")).counterparty_id
    end
  end

  test "não cadastra o CNPJ do próprio workspace, nem o de uma filial" do
    @workspace.update!(tax_id: "11222333000181")

    assert_no_difference -> { Counterparty.count } do
      assert_nil confirm(document_with(tax_id: CNPJ_NUMBER)).counterparty_id
      assert_nil confirm(document_with(tax_id: "11.222.333/0002-62")).counterparty_id
    end
  end

  test "não enxerga nem usa o cadastro de outro workspace" do
    other = Workspace.create!(name: "Outro WS", kind: "empresa", owner: @user)
    theirs = other.counterparties.create!(name: "Deles", kind: "supplier", tax_id: CNPJ_NUMBER)

    tx = confirm(document_with(tax_id: CNPJ_NUMBER, kind: "income"))

    assert_equal @workspace, tx.counterparty.workspace
    assert_not_equal theirs, tx.counterparty
    assert_equal "supplier", theirs.reload.kind
  end

  test "CPF na nota é do comprador: cupom lido por OCR não vira fornecedor" do
    doc = document_with(tax_id: CPF_NUMBER, text: "CUPOM FISCAL ELETRÔNICO\nCPF do consumidor #{CPF_NUMBER}")

    assert_no_difference -> { Counterparty.count } do
      assert_nil confirm(doc).counterparty_id
    end

    # Quem cadastrou esse CPF de propósito continua vendo a nota vinculada.
    cp = @workspace.counterparties.create!(name: "Feirante", kind: "supplier", tax_id: CPF_NUMBER)
    assert_equal cp, confirm(document_with(tax_id: CPF_NUMBER, text: "NOTA FISCAL")).counterparty
  end

  test "sem nome legível usa o número, com o CPF mascarado" do
    assert_equal "CNPJ #{CNPJ_NUMBER}", confirm(document_with(tax_id: CNPJ_NUMBER, name: nil)).counterparty.name
    assert_equal "CPF ***.982.247-**", confirm(document_with(tax_id: CPF_NUMBER, name: nil)).counterparty.name
  end

  def link_for(document)
    tx = Aionis::Documents::TransactionBuilder.build(document)
    [ tx, Aionis::Documents::CounterpartyLink.new(tx, document.latest_extraction) ]
  end

  test "falha no cadastro não derruba a transação nem o lançamento" do
    tx, link = link_for(document_with(tax_id: CNPJ_NUMBER))
    link.define_singleton_method(:register) { ActiveRecord::Base.connection.execute("select 1/0") }

    assert_nil link.call
    assert tx.save, tx.errors.full_messages.to_sentence
    assert_nil tx.counterparty_id
  end

  test "cadastro criado por outra leitura no meio do caminho é reaproveitado" do
    cp = @workspace.counterparties.create!(name: "Chegou antes", kind: "supplier", tax_id: CNPJ_NUMBER)
    tx, link = link_for(document_with(tax_id: CNPJ_NUMBER))
    searches = 0
    link.define_singleton_method(:existing) { (searches += 1) == 1 ? nil : super() }

    assert_no_difference -> { Counterparty.count } do
      link.call
    end
    assert_equal cp, tx.counterparty
  end

  test "XML fiscal de ponta a ponta cadastra o emitente" do
    doc = @workspace.documents.new(source: "web")
    doc.file.attach(io: file_fixture("sample_nfe.xml").open, filename: "nota.xml", content_type: "application/xml")
    doc.save!
    Aionis::DocumentExtractionService.call(doc)

    cp = confirm(doc.reload).counterparty

    assert_equal [ "Loja do Bairro Comercio LTDA", CNPJ_NUMBER, "xml" ], [ cp.name, cp.tax_id, cp.tax_id_source ]
  end

  test "correção feita numa nota vale para a próxima, mesmo contra o histórico" do
    usual, corrected = %w[Insumos Limpeza].map do |name|
      Category.create!(name: "#{name} #{SecureRandom.hex(2)}", kind: "expense",
                       cost_type: "variable", essentiality: "essential")
    end
    2.times { confirm(document_with(tax_id: CNPJ_NUMBER)).update!(category: usual) }
    tx = confirm(document_with(tax_id: CNPJ_NUMBER))
    tx.update!(category: corrected, classification_source: "manual", classification_confidence: 100)
    Aionis::RuleLearner.for(tx).call

    assert_equal corrected, confirm(document_with(tax_id: CNPJ_NUMBER)).category
  end
end
