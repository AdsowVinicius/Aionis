require "test_helper"

class Aionis::LancamentosEIndicadoresTest < ActiveSupport::TestCase
  NFE = Rails.root.join("test/fixtures/files/sample_nfe.xml")
  # CNPJ com letras de exemplo, com dígitos verificadores válidos.
  ALFA = "12.ABC.345/01DE-35"

  setup do
    user = User.create!(name: "L", email: "lanc_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @ws = Workspace.create!(name: "WS", kind: "empresa", owner: user)
  end

  def tx(kind: "expense", cents: 1_000, on: Date.current, **extra)
    @ws.financial_transactions.create!(
      { kind: kind, description: "x", amount_cents: cents, origin: "manual",
        status: "confirmed", transacted_on: on }.merge(extra)
    )
  end

  # --- CNPJ com letras ---

  test "aceita CNPJ com letras e recusa dígito verificador errado" do
    assert @ws.counterparties.new(name: "F", kind: "supplier", tax_id: ALFA).valid?
    assert Workspace.new(name: "W", kind: "empresa", owner: @ws.owner, tax_id: ALFA).valid?
    assert_not @ws.counterparties.new(name: "F", kind: "supplier", tax_id: "12.ABC.345/01DE-00").valid?
  end

  test "matriz e filial são o mesmo dono; CPF só se for igual" do
    assert Aionis::TaxId.same_owner?("11.222.333/0001-81", "11222333000262")
    assert_not Aionis::TaxId.same_owner?("11222333000181", "98765432000188")
    assert_not Aionis::TaxId.same_owner?(nil, "11222333000181")
    assert_not Aionis::TaxId.same_owner?("529.982.247-25", "111.444.777-35")
  end

  # --- Nota de venda ---

  test "nota emitida pelo próprio CNPJ entra como receita, com o comprador como contraparte" do
    result = Aionis::FiscalXmlParser.call(File.read(NFE), own_tax_id: "11.222.333/0001-81")

    assert_equal "income", result.suggested_transaction_data["kind"]
    assert_equal "Cliente Exemplo LTDA", result.suggested_transaction_data["counterparty_name_snapshot"]
    assert_equal "98.765.432/0001-88", result.suggested_transaction_data["counterparty_tax_id_snapshot"]
  end

  test "sem CNPJ no espaço a nota continua sendo despesa" do
    result = Aionis::FiscalXmlParser.call(File.read(NFE))

    assert_equal "expense", result.suggested_transaction_data["kind"]
    assert_nil result.suggested_transaction_data["due_on"]
  end

  test "duplicata com vencimento futuro vira conta em aberto" do
    due = Date.current + 20
    xml = File.read(NFE).sub("<total>", "<cobr><dup><nDup>001</nDup><dVenc>#{due.iso8601}</dVenc></dup></cobr><total>")

    suggestion = Aionis::FiscalXmlParser.call(xml).suggested_transaction_data

    assert_equal due.iso8601, suggestion["due_on"]
    assert_equal "open", suggestion["settlement_status"]
  end

  # --- Leitura por imagem ---

  test "boleto sem pagamento é conta a pagar" do
    due = Date.current + 7
    text = "Boleto Bancário\nBeneficiário: Energia SA\nVencimento #{due.strftime('%d/%m/%Y')}\nValor R$ 250,00\nRecibo do Pagador"

    suggestion = Aionis::OcrNormalizer.call(text).suggested_transaction_data

    assert_equal due.iso8601, suggestion["due_on"]
    assert_equal "open", suggestion["settlement_status"]
  end

  test "comprovante de pagamento não vira conta a pagar" do
    text = "Comprovante de pagamento\nVencimento #{(Date.current + 7).strftime('%d/%m/%Y')}\nValor R$ 250,00"

    assert_nil Aionis::OcrNormalizer.call(text).suggested_transaction_data["due_on"]
  end

  test "cupom com o meu CNPJ como emitente é venda" do
    text = "DANFE NFC-e\nMINHA LOJA\nCNPJ 11.222.333/0001-81\nTotal R$ 80,00"

    suggestion = Aionis::OcrNormalizer.call(text, own_tax_id: "11222333000181").suggested_transaction_data

    assert_equal "income", suggestion["kind"]
    assert_nil suggestion["counterparty_tax_id_snapshot"]
  end

  test "lê CNPJ com letras no texto sem confundir código qualquer" do
    com = Aionis::OcrNormalizer.call("LOJA\nCNPJ #{ALFA}\nTotal R$ 10,00").suggested_transaction_data
    sem = Aionis::OcrNormalizer.call("LOJA\nPedido ABCDEFGH000199\nTotal R$ 10,00").suggested_transaction_data

    assert_equal ALFA, com["counterparty_tax_id_snapshot"]
    assert_nil sem["counterparty_tax_id_snapshot"]
  end

  # --- O que conta no caixa ---

  test "leitura pendente e conta em aberto ficam fora do caixa" do
    tx(cents: 100)
    tx(cents: 200, origin: "document", status: "pending")
    tx(cents: 400, settlement_status: "open", due_on: Date.current + 5)
    tx(cents: 800, status: "cancelled")

    assert_equal 100, @ws.financial_transactions.cash.sum(:amount_cents)
  end

  # --- Indicadores ---

  test "espaço sem movimento não recebe nota de saúde" do
    health = Aionis::Analytics::HealthScore.call(@ws)

    assert_equal "no_data", health.band
    assert_nil health.score
  end

  test "despesa sem nenhuma receita no mês pesa contra" do
    tx(cents: 50_000)

    assert_operator Aionis::Analytics::HealthScore.call(@ws).score, :<, 70
  end

  test "categoria única, dona de tudo, é classe A" do
    category = Category.create!(name: "Única #{SecureRandom.hex(3)}", kind: "expense")
    tx(cents: 10_000, category: category)

    assert_equal "A", Aionis::Analytics::AbcCurve.call(@ws).first[:klass]
  end

  test "lançamento com data futura não entra no saldo acumulado" do
    tx(kind: "income", cents: 10_000)
    tx(kind: "income", cents: 99_000, on: Date.current + 40)

    assert_equal 10_000, Aionis::Analytics::Kpis.call(@ws).general_balance_cents
  end

  test "variação compara com o mesmo período do mês anterior" do
    today = Date.new(2027, 3, 10)
    tx(kind: "income", cents: 1_000, on: Date.new(2027, 2, 5))
    tx(kind: "income", cents: 9_000, on: Date.new(2027, 2, 25))

    assert_equal 1_000, Aionis::Analytics::Kpis.new(@ws, on: today).call.previous_income_cents
  end

  test "projeção soma o que já está agendado quando passa da média" do
    today = Date.new(2027, 3, 10)
    tx(cents: 1_000, on: Date.new(2027, 2, 5))
    tx(cents: 7_000, on: today, settlement_status: "open", due_on: Date.new(2027, 4, 10))

    april = Aionis::Analytics::Forecast.new(@ws, on: today).call.first

    assert_equal 7_000, april[:projected_expense_cents]
  end
end

class Aionis::EntradasSuspeitasTest < ActiveSupport::TestCase
  NFE = Rails.root.join("test/fixtures/files/sample_nfe.xml")

  test "XML com DOCTYPE é recusado sem processar" do
    xml = '<?xml version="1.0"?><!DOCTYPE r [<!ENTITY a "x"><!ENTITY b "&a;">]><r>&b;</r>'

    result = Aionis::FiscalXmlParser.call(xml)

    assert_not result.success?
    assert_match "DOCTYPE", result.error
  end

  test "CPF na nota do comprador não transforma compra em venda" do
    text = "CUPOM FISCAL\nLOJA\nCPF 529.982.247-25\nTotal R$ 30,00"

    suggestion = Aionis::OcrNormalizer.call(text, own_tax_id: "52998224725").suggested_transaction_data

    assert_equal "expense", suggestion["kind"]
  end

  test "nota parcelada avisa quantas parcelas são" do
    first = Date.current + 30
    dups = [ first, first + 30 ].map { |d| "<dup><dVenc>#{d.iso8601}</dVenc></dup>" }.join
    xml = File.read(NFE).sub("<total>", "<cobr>#{dups}</cobr><total>")

    suggestion = Aionis::FiscalXmlParser.call(xml).suggested_transaction_data

    assert_equal 2, suggestion["installments"]
    assert_equal first.iso8601, suggestion["due_on"]
  end
end

class Aionis::UsoRealTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: "U", email: "uso_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "mei", owner: @user)
  end

  test "palavra-chave só casa como palavra inteira" do
    rule = CategoryRule.new(name: "Impostos", keywords: "iss, tim, das mei")
    context = ->(text) { Aionis::ClassificationEngine::Context.new(workspace: @workspace, description: text) }

    assert_not rule.matches?(context.("Data de emissão 01/01, último item"))
    assert rule.matches?(context.("Guia de ISS"))
    assert rule.matches?(context.("DAS MEI janeiro"))
  end

  test "confirmar o lançamento tira o documento da revisão" do
    document = @workspace.documents.create!(source: "web", status: "review",
      file: { io: File.open(Rails.root.join("test/fixtures/files/sample.png")), filename: "a.png", content_type: "image/png" })

    @workspace.financial_transactions.create!(kind: "expense", description: "x", amount_cents: 100,
      origin: "document", status: "confirmed", document: document)

    assert document.reload.processed?
  end

  test "top fornecedores usa o nome lido da nota quando não há cadastro" do
    @workspace.financial_transactions.create!(kind: "expense", description: "x", amount_cents: 500,
      origin: "manual", status: "confirmed", transacted_on: Date.current, counterparty_name_snapshot: "Posto Exemplo")

    names = Aionis::Analytics::Rankings.new(@workspace).top_counterparties.map { |r| r[:name] }

    assert_equal [ "Posto Exemplo" ], names
  end
end
