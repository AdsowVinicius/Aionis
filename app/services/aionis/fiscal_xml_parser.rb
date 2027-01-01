# frozen_string_literal: true

module Aionis
  # Parser interno de documentos fiscais eletrônicos brasileiros: NF-e / NFC-e e
  # NFS-e do padrão nacional.
  #
  # É o passo 1 do pipeline descrito no CLAUDE.md: "XML fiscal: parser interno".
  # Puro Ruby (Nokogiri), sem OCR/IA. Extrai valor, data, emitente, CPF/CNPJ e
  # descrição, calcula um score de confiança e monta uma sugestão de lançamento.
  # IBS/CBS são só copiados do documento: aqui não se calcula imposto.
  #
  # Segue a regra de produto: CPF/CNPJ é desejável mas NUNCA obrigatório — a
  # ausência dele jamais faz o parsing falhar.
  #
  # Uso:
  #   result = Aionis::FiscalXmlParser.new(xml_string).call
  #   result.success?                    # => true/false
  #   result.confidence                  # => 0..100
  #   result.fields                      # => Hash com dados brutos extraídos
  #   result.suggested_transaction_data  # => Hash pronto para pré-preencher lançamento
  class FiscalXmlParser
    PROCESSOR_NAME    = "fiscal_xml_parser"
    PROCESSOR_VERSION = "1.1"
    NFSE_NAMESPACE    = "http://www.sped.fazenda.gov.br/nfse"

    Result = Struct.new(
      :success, :confidence, :fields, :suggested_transaction_data, :error,
      keyword_init: true
    ) do
      def success? = success
    end

    # own_tax_id: CPF/CNPJ do workspace, se informado — é o que separa venda de compra.
    def initialize(xml, default_kind: "expense", own_tax_id: nil)
      @xml          = xml.to_s
      @default_kind = default_kind
      @own_tax_id   = own_tax_id
    end

    def self.call(xml, **opts) = new(xml, **opts).call

    def call
      doc = Nokogiri::XML(@xml)
      # Nota fiscal não tem DOCTYPE; entidades declaradas nele derrubam o processo
      # quando os namespaces são removidos. Recusa antes de tocar no documento.
      return failure("XML com DOCTYPE não é aceito") if doc.internal_subset

      # O namespace separa a NFS-e nacional dos leiautes próprios de prefeituras.
      nfse = doc.at_xpath("//n:infNFSe", "n" => NFSE_NAMESPACE).present?
      doc.remove_namespaces!

      inf = doc.at_xpath(nfse ? "//infNFSe" : "//infNFe")
      return failure("XML não reconhecido como NF-e, NFC-e ou NFS-e nacional") if inf.nil?

      fields = nfse ? extract_nfse_fields(inf) : extract_fields(inf)
      @sale = own_sale?(inf, fields)
      use_buyer_as_counterparty(inf.at_xpath(nfse ? "DPS/infDPS/toma" : "dest"), fields) if @sale
      confidence = score(fields)

      Result.new(
        success:    fields[:amount_cents].present?,
        confidence: confidence,
        fields:     fields,
        suggested_transaction_data: build_suggestion(fields),
        error:      nil
      )
    rescue => e
      failure("Falha ao interpretar XML fiscal: #{e.message}")
    end

    private

    def extract_fields(inf)
      emit  = inf.at_xpath("emit")
      ide   = inf.at_xpath("ide")
      total = inf.at_xpath("total/ICMSTot")

      tax_id, tax_id_type = extract_tax_id(emit)

      {
        amount_cents:   parse_amount(text(total, "vNF")),
        issued_on:      parse_date(text(ide, "dhEmi") || text(ide, "dEmi")),
        counterparty_name: text(emit, "xNome") || text(emit, "xFant"),
        tax_id:         tax_id,
        tax_id_type:    tax_id_type,
        number:         text(ide, "nNF"),
        series:         text(ide, "serie"),
        nat_op:         text(ide, "natOp"),
        access_key:     inf["Id"].to_s.sub(/\ANFe/, "").presence,
        items:          extract_items(inf),
        due_on:         extract_due_on(inf),
        installments:   (count = inf.xpath("cobr/dup").size) > 1 ? count : nil,
        reported_ibs_cents: parse_amount(text(inf, "total/IBSCBSTot/gIBS/vIBS")),
        reported_cbs_cents: parse_amount(text(inf, "total/IBSCBSTot/gCBS/vCBS")),
        reported_total_with_taxes_cents: parse_amount(text(inf, "total/vNFTot"))
      }
    end

    # NFS-e nacional: a nota (infNFSe) traz dentro a declaração do serviço (DPS).
    # Caminhos conferidos nas notas técnicas SE/CGNFS-e 008 (DANFSe) e 009.
    def extract_nfse_fields(inf)
      dps   = inf.at_xpath("DPS/infDPS")
      prest = dps&.at_xpath("prest")
      # tpEmit 2 ou 3: quem emitiu foi o tomador ou o intermediário, não o prestador.
      issuer = inf.at_xpath("emit") if text(dps, "tpEmit").in?([ nil, "1" ])

      tax_id, tax_id_type = extract_tax_id(prest)
      tax_id, tax_id_type = extract_tax_id(issuer) if tax_id.nil?

      totals = inf.at_xpath("IBSCBS/totCIBS")

      {
        document_type:  "nfse",
        amount_cents:   positive_amount(text(inf, "valores/vLiq")) ||
                        positive_amount(text(dps, "valores/vServPrest/vServ")),
        issued_on:      parse_date(text(dps, "dhEmi") || text(dps, "dCompet")),
        competence_on:  parse_date(text(dps, "dCompet")),
        # Quando o próprio prestador emite, o nome vem só no grupo emit.
        counterparty_name: text(prest, "xNome") || text(issuer, "xNome"),
        tax_id:         tax_id,
        tax_id_type:    tax_id_type,
        number:         text(inf, "nNFSe"),
        series:         text(dps, "serie"),
        access_key:     (inf["Id"] || inf["id"]).to_s.sub(/\ANFS/, "").presence,
        items:          [ text(dps, "serv/cServ/xDescServ")&.squish ].compact,
        due_on:         nil,
        # No Simples Nacional os valores podem vir só no grupo gTribSN.
        reported_ibs_cents: parse_amount(text(totals, "gIBS/vIBSTot") || text(totals, "gTribSN/vIBSSN")),
        reported_cbs_cents: parse_amount(text(totals, "gCBS/vCBS") || text(totals, "gTribSN/vCBSSN")),
        reported_total_with_taxes_cents: parse_amount(text(totals, "vTotNF"))
      }
    end

    # Nota emitida por mim é venda. tpNF 0 é nota de entrada: continua despesa.
    # (A NFS-e não tem tpNF.)
    def own_sale?(inf, fields)
      Aionis::TaxId.same_owner?(fields[:tax_id], @own_tax_id) && text(inf.at_xpath("ide"), "tpNF") != "0"
    end

    def use_buyer_as_counterparty(buyer, fields)
      fields[:counterparty_name] = text(buyer, "xNome")
      fields[:tax_id], fields[:tax_id_type] = extract_tax_id(buyer)
    end

    # Duplicata com vencimento depois da emissão é conta em aberto. Vencida há
    # muito tempo provavelmente já foi paga.
    def extract_due_on(inf)
      issued = parse_date(text(inf.at_xpath("ide"), "dhEmi") || text(inf.at_xpath("ide"), "dEmi"))
      due = inf.xpath("cobr/dup/dVenc").filter_map { |n| parse_date(n.text) }
               .select { |d| issued.nil? || d > issued }.min
      due if due && due >= Date.current - 30
    end

    def extract_items(inf)
      inf.xpath("det/prod/xProd").map { |n| n.text.strip }.reject(&:blank?).first(10)
    end

    def extract_tax_id(party)
      return [nil, nil] if party.nil?

      if (cnpj = text(party, "CNPJ")).present?
        [cnpj, "cnpj"]
      elsif (cpf = text(party, "CPF")).present?
        [cpf, "cpf"]
      else
        [nil, nil]
      end
    end

    def build_suggestion(fields)
      {
        "kind"                       => (@sale ? "income" : @default_kind),
        "due_on"                     => fields[:due_on]&.iso8601,
        "installments"               => fields[:installments],
        "settlement_status"          => ("open" if fields[:due_on]),
        "description"                => suggested_description(fields),
        "amount_cents"               => fields[:amount_cents],
        "transacted_on"              => fields[:issued_on]&.iso8601,
        "counterparty_name_snapshot" => fields[:counterparty_name],
        "counterparty_tax_id_snapshot" => normalized_tax_id(fields),
        "counterparty_tax_id_status" => tax_id_status(fields),
        # Sem valor no documento a chave não existe: nunca vira zero.
        "reported_ibs_cents"         => fields[:reported_ibs_cents],
        "reported_cbs_cents"         => fields[:reported_cbs_cents],
        "reported_total_with_taxes_cents" => fields[:reported_total_with_taxes_cents]
      }.compact
    end

    def suggested_description(fields)
      base = fields[:counterparty_name].presence || fields[:nat_op].presence
      label =
        if fields[:number].present?
          "#{fields[:document_type] == "nfse" ? "NFS-e" : "NF"} #{fields[:number]}"
        else
          "Documento fiscal"
        end
      # A descrição do serviço na NFS-e pode ter centenas de caracteres.
      first_item = fields[:items].first&.truncate(120)
      parts = [base, label, first_item].compact.uniq
      parts.join(" — ").presence || "Documento fiscal"
    end

    # Score de confiança conforme faixas do CLAUDE.md (0-60 baixa, 61-85 média,
    # 86-100 alta). Sem valor, a confiança fica baixa por natureza.
    def score(fields)
      s = 0
      s += 50 if fields[:amount_cents].present?
      s += 20 if fields[:issued_on].present?
      # Na venda ao consumidor não há comprador: nada ficou por ler.
      s += 20 if fields[:counterparty_name].present? || @sale
      s += 10 if valid_tax_id?(fields)
      [s, 100].min
    end

    def tax_id_status(fields)
      return "not_informed" if fields[:tax_id].blank?
      valid_tax_id?(fields) ? "informed" : "invalid"
    end

    def valid_tax_id?(fields)
      raw = fields[:tax_id]
      return false if raw.blank?

      case fields[:tax_id_type]
      when "cnpj" then CNPJ.valid?(raw, strict: false)
      when "cpf"  then CPF.valid?(raw, strict: false)
      else false
      end
    end

    def normalized_tax_id(fields)
      return nil if fields[:tax_id].blank?

      case fields[:tax_id_type]
      when "cnpj" then CNPJ.new(fields[:tax_id]).formatted
      when "cpf"  then CPF.new(fields[:tax_id]).formatted
      else fields[:tax_id]
      end
    rescue StandardError
      fields[:tax_id]
    end

    # Helpers de leitura

    def text(node, name)
      return nil if node.nil?
      child = node.at_xpath(name)
      child&.text&.strip.presence
    end

    def parse_amount(str)
      return nil if str.blank?
      BigDecimal(str).mult(100, 10).to_i
    rescue ArgumentError, TypeError
      nil
    end

    def positive_amount(str)
      cents = parse_amount(str)
      cents if cents&.positive?
    end

    def parse_date(str)
      return nil if str.blank?
      # dhEmi vem como ISO8601 com timezone; dEmi vem como AAAA-MM-DD
      Date.parse(str)
    rescue ArgumentError, TypeError
      nil
    end

    def failure(message)
      Result.new(
        success: false, confidence: 0, fields: {},
        suggested_transaction_data: {}, error: message
      )
    end
  end
end
