# Monta extratos OFX de mentira (formato 1.x/SGML, como os bancos brasileiros mandam).
module OfxHelpers
  HEADER = "OFXHEADER:100\r\nDATA:OFXSGML\r\nVERSION:102\r\nSECURITY:NONE\r\nENCODING:USASCII\r\nCHARSET:1252\r\n\r\n"

  # lines: [ fitid, "AAAAMMDD", valor, histórico ]
  def ofx(lines, bank: "0341", account: "12345-6", branch: nil, type: "CHECKING", balance: nil)
    trns = lines.map do |fitid, date, amount, memo|
      "<STMTTRN>\r\n<TRNTYPE>OTHER\r\n<DTPOSTED>#{date}100000[-3:BRT]\r\n<TRNAMT>#{amount}\r\n" \
        "#{"<FITID>#{fitid}\r\n" if fitid}<MEMO>#{memo}\r\n</STMTTRN>\r\n"
    end.join
    ledger = balance ? "<LEDGERBAL>\r\n<BALAMT>#{balance}\r\n<DTASOF>20260131\r\n</LEDGERBAL>\r\n" : ""

    "#{HEADER}<OFX>\r\n<BANKMSGSRSV1>\r\n<STMTTRNRS>\r\n<STMTRS>\r\n<CURDEF>BRL\r\n" \
      "<BANKACCTFROM>\r\n<BANKID>#{bank}\r\n#{"<BRANCHID>#{branch}\r\n" if branch}<ACCTID>#{account}\r\n" \
      "<ACCTTYPE>#{type}\r\n</BANKACCTFROM>\r\n<BANKTRANLIST>\r\n#{trns}</BANKTRANLIST>\r\n#{ledger}" \
      "</STMTRS>\r\n</STMTTRNRS>\r\n</BANKMSGSRSV1>\r\n</OFX>\r\n"
  end
end
