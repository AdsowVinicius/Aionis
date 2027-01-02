# Textos do tutorial. Uma lista só, usada pelo passo a passo e pela página "Como usar".
module GuideHelper
  GuideSection = Struct.new(:title, :menu, :purpose, :how, :path, :tour, :service, keyword_init: true)

  def guide_sections(workspace)
    [
      GuideSection.new(title: "Enviar documento", menu: "Documentos", tour: true,
        purpose: "Poupa digitação: o Aionis lê a nota por você.",
        how: "Toque em Documentos e envie foto, PDF ou XML de nota, cupom, boleto ou comprovante. Depois confira o que foi lido e confirme. Nada é lançado sem você ver.",
        path: workspace_documents_path(workspace)),
      GuideSection.new(title: "Lançamentos", menu: "Lançamentos", tour: true,
        purpose: "Tudo o que entrou e saiu, num lugar só.",
        how: "Toque em Novo lançamento, informe valor e descrição e salve. Fornecedor, categoria e CPF/CNPJ são opcionais.",
        path: workspace_financial_transactions_path(workspace)),
      GuideSection.new(title: "Contas a pagar e a receber", menu: "Contas", tour: true,
        purpose: "Não perder vencimento e saber o que ainda vai cair.",
        how: "Cadastre a conta com o vencimento. Quando pagar ou receber, dê a baixa. Enquanto está em aberto, ela não entra no saldo.",
        path: workspace_payables_path(workspace)),
      GuideSection.new(title: "Extrato do banco", menu: "Conciliação", tour: true,
        purpose: "Conferir o que o banco mostra com o que você lançou.",
        how: "Baixe o extrato em OFX no seu banco e importe em Conciliação. O Aionis casa os valores e dá baixa nas contas pagas; o que ficar em dúvida, você confirma. Se o banco mostrar menos que a conta (imposto retido ou pagamento em partes), você diz se foi o total ou só uma parte.",
        path: workspace_reconciliations_path(workspace)),
      GuideSection.new(title: "Painel", menu: "Dashboard", tour: true,
        purpose: "Ver em um minuto como está o dinheiro.",
        how: "Mostra saldo, receitas, despesas, gastos por categoria, contas vencendo e a saúde financeira. Ele se enche sozinho conforme você lança.",
        path: workspace_dashboard_path(workspace)),
      GuideSection.new(title: "Assistente", menu: "Assistente", tour: true, service: :ai,
        purpose: "Perguntar em vez de procurar.",
        how: "Escreva como falaria: \"quanto gastei com combustível este mês?\" ou \"o que vence esta semana?\".",
        path: workspace_chat_path(workspace)),
      GuideSection.new(title: "WhatsApp", menu: "WhatsApp", tour: true, service: :whatsapp,
        purpose: "Mandar a nota na hora da compra, sem abrir o site.",
        how: "Cadastre seu número em WhatsApp, confirme o código e envie a foto da nota na conversa.",
        path: workspace_whatsapp_channels_path(workspace)),
      GuideSection.new(title: "Alertas", menu: "Alertas",
        purpose: "Avisar o que pede atenção.",
        how: "Contas vencidas ou perto de vencer, documentos para revisar e saldo negativo aparecem aqui.",
        path: workspace_alerts_path(workspace)),
      GuideSection.new(title: "Fornecedores e clientes", menu: "Fornecedores",
        purpose: "Saber com quem você mais gasta e de quem mais recebe.",
        how: "São criados a partir das notas. O CPF/CNPJ ajuda a não duplicar, mas é opcional.",
        path: workspace_counterparties_path(workspace)),
      GuideSection.new(title: "Categorias e regras", menu: "Categorias e Regras",
        purpose: "Organizar os gastos do seu jeito.",
        how: "Escolha a categoria ao conferir um lançamento. O Aionis aprende com suas correções; em Regras você ajusta o que ele faz sozinho.",
        path: workspace_categories_path(workspace)),
      (GuideSection.new(title: "Acesso do contador", menu: "Contador",
        purpose: "Parar de mandar nota por nota no fim do mês.",
        how: "Informe o e-mail do contador e mande o link. Ele aceita com a conta dele e você toca em Liberar. Aí ele vê este espaço e baixa a planilha, mas não altera nada. Você tira o acesso quando quiser.",
        path: workspace_accountant_accesses_path(workspace)) if workspace.owner_id == current_user.id),
      GuideSection.new(title: "Configurações e seus dados", menu: "Configurações",
        purpose: "Manter o cadastro certo e levar seus dados quando quiser.",
        how: "Informe o CNPJ (opcional) para nota de venda sua entrar como receita. Aqui também ficam o nome do espaço e o download dos seus dados.",
        path: workspace_settings_path(workspace)),
      GuideSection.new(title: "Plano e pagamento", menu: "Plano e pagamento",
        purpose: "Ver o limite do mês e assinar.",
        how: "Mostra quantos documentos e mensagens você já usou. Dá para pagar com cartão, Pix ou boleto e cancelar quando quiser.",
        path: workspace_billing_path(workspace))
    ].compact
  end

  # Passos do painel, marcados sozinhos conforme o uso.
  def first_steps(workspace)
    entries = workspace.financial_transactions.where.not(status: "cancelled")
    steps = [
      [ "Envie sua primeira nota ou boleto", workspace.documents.exists?, new_workspace_document_path(workspace) ],
      [ "Faça um lançamento", entries.exists?, new_workspace_financial_transaction_path(workspace) ],
      [ "Cadastre uma conta com vencimento", entries.where.not(settlement_status: nil).exists?, new_workspace_payable_path(workspace) ],
      [ "Importe o extrato do banco (OFX)", workspace.bank_transactions.exists?, workspace_reconciliations_path(workspace) ]
    ]
    steps << [ "Informe o CNPJ (opcional)", workspace.tax_id.present?, workspace_settings_path(workspace) ] unless workspace.kind == "cpf"
    steps
  end
end
