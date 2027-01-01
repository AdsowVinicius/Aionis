require "test_helper"

class Aionis::NfseEIbsCbsTest < ActiveSupport::TestCase
  NFSE       = Rails.root.join("test/fixtures/files/sample_nfse.xml")
  NFE        = Rails.root.join("test/fixtures/files/sample_nfe.xml")
  NFE_IBSCBS = Rails.root.join("test/fixtures/files/sample_nfe_ibscbs.xml")
  REPORTED   = FinancialTransaction::REPORTED_TAXES

  setup do
    user = User.create!(name: "N", email: "nfse_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @ws = Workspace.create!(name: "WS", kind: "empresa", owner: user)
  end

  def nfse = File.read(NFSE, encoding: "UTF-8")

  def read(xml, **opts) = Aionis::FiscalXmlParser.call(xml, **opts)

  def document_from(path)
    doc = @ws.documents.new(source: "web", status: "pending")
    doc.file.attach(io: File.open(path), filename: File.basename(path), content_type: "text/xml")
    doc.save!
    Aionis::DocumentExtractionService.call(doc)
    doc.reload
  end

  # --- NFS-e ---

  test "lê a NFS-e nacional: líquido, data de emissão, prestador e serviço" do
    result = read(nfse)
    s = result.suggested_transaction_data

    assert result.success?, result.error
    assert_equal 100, result.confidence
    assert_equal "expense", s["kind"]
    assert_equal 142_500, s["amount_cents"]
    assert_equal "2027-01-15", s["transacted_on"]
    # Quando o prestador emite, o nome dele vem só no grupo emit.
    assert_equal "Alfa Serviços de Informática LTDA", s["counterparty_name_snapshot"]
    assert_equal "11.222.333/0001-81", s["counterparty_tax_id_snapshot"]
    assert_equal "informed", s["counterparty_tax_id_status"]
    assert_equal "Alfa Serviços de Informática LTDA — NFS-e 45 — Suporte mensal do sistema de gestão", s["description"]
    assert_equal "45", result.fields[:number]
    assert_equal Date.new(2027, 1, 14), result.fields[:competence_on]
    assert_equal "35503082211222333000181000000000004527011234567890", result.fields[:access_key]
    assert_not s.key?("due_on")
  end

  test "NFS-e emitida pelo meu CNPJ é receita, com o tomador como cliente" do
    s = read(nfse, own_tax_id: "11.222.333/0001-81").suggested_transaction_data

    assert_equal "income", s["kind"]
    assert_equal "Cliente de Serviços LTDA", s["counterparty_name_snapshot"]
    assert_equal "11.444.777/0001-61", s["counterparty_tax_id_snapshot"]
  end

  test "venda sem tomador identificado continua sendo receita" do
    xml = nfse.sub(%r{<toma>.*</toma>}m, "")
    result = read(xml, own_tax_id: "11222333000181")

    assert result.success?
    assert_equal "income", result.suggested_transaction_data["kind"]
    assert_not result.suggested_transaction_data.key?("counterparty_name_snapshot")
    assert_equal "not_informed", result.suggested_transaction_data["counterparty_tax_id_status"]
  end

  test "nota emitida pelo tomador não confunde o emitente com o prestador" do
    xml = nfse.sub("<tpEmit>1</tpEmit>", "<tpEmit>2</tpEmit>")
              .sub(%r{<emit>.*?</emit>}m, "<emit><CNPJ>11444777000161</CNPJ><xNome>Eu Mesmo</xNome></emit>")
              .sub(%r{<prest>.*?</prest>}m, "<prest><CNPJ>11222333000181</CNPJ><xNome>Quem Prestou</xNome></prest>")

    s = read(xml, own_tax_id: "11444777000161").suggested_transaction_data

    assert_equal "expense", s["kind"]
    assert_equal "Quem Prestou", s["counterparty_name_snapshot"]
    assert_equal "11.222.333/0001-81", s["counterparty_tax_id_snapshot"]
  end

  test "sem vLiq usa o valor do serviço" do
    assert_equal 150_000, read(nfse.sub("<vLiq>1425.00</vLiq>", "")).suggested_transaction_data["amount_cents"]
  end

  test "NFS-e sem CPF/CNPJ é lida normalmente" do
    xml = nfse.gsub(%r{<CNPJ>\d+</CNPJ>}, "")
    result = read(xml)

    assert result.success?
    assert_equal 142_500, result.suggested_transaction_data["amount_cents"]
    assert_equal "not_informed", result.suggested_transaction_data["counterparty_tax_id_status"]
    assert_not result.suggested_transaction_data.key?("counterparty_tax_id_snapshot")
  end

  test "XML com infNFSe fora do padrão nacional não é lido" do
    result = read(nfse.gsub("http://www.sped.fazenda.gov.br/nfse", "http://prefeitura.exemplo/nfse"))

    assert_not result.success?
    assert_match "NFS-e nacional", result.error
  end

  # --- IBS/CBS informado no documento ---

  test "copia IBS, CBS e total da NFS-e" do
    s = read(nfse).suggested_transaction_data

    assert_equal [ 150, 13_200, 155_850 ], s.values_at(*REPORTED)
  end

  test "NFS-e do Simples Nacional usa o grupo gTribSN" do
    xml = nfse.sub(%r{<gIBS>.*</gCBS>}m, "<gTribSN><vIBSSN>0.80</vIBSSN><vCBSSN>7.10</vCBSSN></gTribSN>")

    assert_equal [ 80, 710, 155_850 ], read(xml).suggested_transaction_data.values_at(*REPORTED)
  end

  test "copia IBS, CBS e total da NF-e sem mudar o valor do lançamento" do
    s = read(File.read(NFE_IBSCBS)).suggested_transaction_data

    assert_equal [ 15, 1_320, 16_335 ], s.values_at(*REPORTED)
    assert_equal 15_000, s["amount_cents"]
  end

  test "documento sem IBS/CBS fica vazio, nunca zero" do
    [ File.read(NFE), nfse.sub(%r{<IBSCBS>.*?</IBSCBS>}m, "") ].each do |xml|
      s = read(xml).suggested_transaction_data
      assert_empty s.keys & REPORTED
    end
  end

  # --- Lançamento e exportação ---

  test "documento NFS-e vira lançamento com os valores informados" do
    doc = document_from(NFSE)
    assert_equal "review", doc.status
    assert_equal "extracted", doc.latest_extraction.status

    tx = Aionis::Documents::TransactionBuilder.new(doc).save_once.transaction

    assert tx.persisted?, tx.errors.full_messages.to_sentence
    assert_equal 142_500, tx.amount_cents
    assert_equal [ 150, 13_200, 155_850 ], tx.reload.attributes.values_at(*REPORTED)
  end

  test "NF-e sem IBS/CBS grava as colunas vazias" do
    tx = Aionis::Documents::TransactionBuilder.new(document_from(NFE)).save_once.transaction

    assert_equal [ nil, nil, nil ], tx.reload.attributes.values_at(*REPORTED)
  end

  test "só um lançamento do documento leva os valores, e soltar o vínculo limpa" do
    doc = document_from(NFSE)
    first = Aionis::Documents::TransactionBuilder.new(doc).save_once.transaction
    second = @ws.financial_transactions.create!(kind: "expense", description: "Parcela", amount_cents: 100,
                                                origin: "manual", document: doc)

    assert_equal [ nil, nil, nil ], second.attributes.values_at(*REPORTED)

    first.update!(description: "Outra descrição")
    assert_equal 150, first.reported_ibs_cents

    first.update!(document: nil)
    assert_equal [ nil, nil, nil ], first.reload.attributes.values_at(*REPORTED)
  end

  test "excluir o documento mantém o que ele informou" do
    doc = document_from(NFSE)
    tx = Aionis::Documents::TransactionBuilder.new(doc).save_once.transaction

    doc.destroy

    assert_equal 150, tx.reload.reported_ibs_cents
  end

  test "CSV só ganha as colunas de IBS/CBS quando algum lançamento tem o valor" do
    plain = @ws.financial_transactions.create!(kind: "expense", description: "Sem nota", amount_cents: 100,
                                               origin: "manual", transacted_on: Date.current)
    assert_not_includes Aionis::Exports::TransactionsCsv.call([ plain ]), "informado no documento"

    tx = Aionis::Documents::TransactionBuilder.new(document_from(NFSE)).save_once.transaction
    header, with_values, without = Aionis::Exports::TransactionsCsv.call([ tx, plain ]).split("\r\n")

    assert_includes header, '"IBS (R$) - informado no documento"'
    assert with_values.end_with?('"1,50";"132,00";"1558,50"'), with_values
    assert without.end_with?('"";"";""'), without
  end
end
