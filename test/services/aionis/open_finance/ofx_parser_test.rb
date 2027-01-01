require "test_helper"
require_relative "../../../support/ofx_helpers"

class Aionis::OpenFinance::Ofx::ParserTest < ActiveSupport::TestCase
  include OfxHelpers

  Parser = Aionis::OpenFinance::Ofx::Parser

  test "lê o formato 1.x (SGML) com conta, lançamentos e saldo" do
    data = ofx([ [ "A1", "20260105", "-1234,56", "PIX ENVIADO" ], [ "A2", "20260106", "1.500,00", "TED RECEBIDA" ] ],
               branch: "0001", balance: "987.65")
    statement = Parser.call(data).sole

    assert_equal "0341", statement.bank_code
    assert_equal "0001", statement.branch
    assert_equal "12345-6", statement.account_id
    assert_equal "checking", statement.kind
    assert_equal 98_765, statement.balance_cents
    assert_equal [ -123_456, 150_000 ], statement.transactions.map(&:amount_cents)
    assert_equal Date.new(2026, 1, 5), statement.transactions.first.posted_on
    assert_equal "A1", statement.transactions.first.fitid
  end

  test "lê o formato 2.x (XML), cartão, entidades e CDATA" do
    data = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <?OFX OFXHEADER="200" VERSION="211"?>
      <OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CURDEF>BRL</CURDEF>
      <CCACCTFROM><ACCTID>5d4f1a2b-99</ACCTID></CCACCTFROM>
      <BANKTRANLIST><STMTTRN><DTPOSTED>20260110</DTPOSTED><TRNAMT>-10.00</TRNAMT><FITID>x1</FITID>
      <NAME>Padaria &amp; Café</NAME><MEMO><![CDATA[Pão <francês>]]></MEMO></STMTTRN></BANKTRANLIST>
      </CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>
    XML
    statement = Parser.call(data).sole

    assert_equal "credit", statement.kind
    assert_equal "Padaria & Café", statement.transactions.sole.name
    assert_equal "Pão <francês>", statement.transactions.sole.memo
  end

  test "entende Windows-1252 mesmo com cabeçalho dizendo outra coisa" do
    data = ofx([ [ "A1", "20260105", "-10.00", "Farmácia São João" ] ]).encode(Encoding::Windows_1252).b

    assert_equal "Farmácia São João", Parser.call(data).sole.transactions.sole.memo
  end

  test "recusa arquivo que não é OFX, grande demais ou em outra moeda" do
    assert_raises(Parser::Error) { Parser.call("data;valor\n01/01;10") }
    assert_raises(Parser::Error) { Parser.call("<OFX></OFX>") }
    assert_raises(Parser::Error) { Parser.call("x" * (Parser::MAX_BYTES + 1)) }
    assert_raises(Parser::Error) { Parser.call(ofx([ [ "a", "20260101", "-1", "x" ] ]).sub("BRL", "USD")) }
    assert_raises(Parser::Error) { Parser.call(ofx([ [ "a", "20260101", "-1", "x" ] ], account: "")) }
  end

  test "arquivo cheio de CDATA sem fim não trava" do
    data = ofx([ [ "a", "20260101", "-1", "x" ] ]) + "]]>" + ("<![CDATA[" * 100_000)

    assert_equal 1, Timeout.timeout(20) { Parser.call(data) }.sole.transactions.size
  end

  test "ignora lançamento sem data, sem valor ou zerado" do
    data = ofx([ [ "a", "00000000", "-1", "x" ], [ "b", "20260101", "0.00", "x" ], [ "c", "20260101", "abc", "x" ],
                 [ "d", "20260101", "-2", "ok" ] ])

    assert_equal [ "d" ], Parser.call(data).sole.transactions.map(&:fitid)
  end
end
