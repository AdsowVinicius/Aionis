# frozen_string_literal: true

module Aionis
  module Exports
    # Os dados de um espaço, para o cliente levar embora (LGPD art. 18: acesso e
    # portabilidade). Tudo parte das associações do próprio workspace, e só entram
    # os campos listados aqui: nada de tokens, códigos de verificação ou o
    # conteúdo bruto do webhook.
    class WorkspaceData
      def self.call(workspace) = new(workspace).call

      def initialize(workspace)
        @workspace = workspace
      end

      def call
        {
          "gerado_em"                 => time(Time.current),
          "espaco"                    => space,
          "lancamentos"               => transactions,
          "fornecedores_clientes"     => counterparties,
          "categorias"                => categories,
          "documentos"                => documents,
          "mensagens"                 => {
            "whatsapp_recebidas" => incoming_messages,
            "whatsapp_enviadas"  => outgoing_messages,
            "assistente"         => agent_messages
          },
          "memoria_do_assistente"     => memories,
          "movimentacoes_bancarias"   => bank_transactions,
          "contadores_com_acesso"     => accountants,
          "pagamentos_da_assinatura"  => payments
        }
      end

      private

      attr_reader :workspace

      def space
        { "nome" => workspace.name, "tipo" => workspace.kind, "cpf_cnpj" => workspace.tax_id,
          "whatsapp" => workspace.whatsapp_number, "criado_em" => time(workspace.created_at) }
      end

      def transactions
        workspace.financial_transactions.includes(:category, :counterparty).order(:id).map do |t|
          { "id" => t.id, "tipo" => t.kind, "descricao" => t.description,
            "valor" => money(t.amount_cents), "data" => t.transacted_on&.iso8601,
            "vencimento" => t.due_on&.iso8601, "liquidado_em" => t.settled_on&.iso8601,
            "pago_ou_recebido" => (money(t.paid_cents) if t.paid_cents),
            "situacao" => t.status, "situacao_da_conta" => t.settlement_status, "origem" => t.origin,
            "categoria" => t.category&.name,
            "fornecedor_cliente" => t.counterparty&.name || t.counterparty_name_snapshot,
            "cpf_cnpj" => t.counterparty&.tax_id || t.counterparty_tax_id_snapshot,
            "documento_id" => t.document_id, "observacoes" => t.notes, "criado_em" => time(t.created_at) }
        end
      end

      def counterparties
        workspace.counterparties.order(:id).map do |c|
          { "id" => c.id, "nome" => c.name, "tipo" => c.kind, "cpf_cnpj" => c.tax_id,
            "observacoes" => c.notes, "criado_em" => time(c.created_at) }
        end
      end

      def categories
        workspace.categories.order(:id).map do |c|
          { "id" => c.id, "nome" => c.name, "tipo" => c.kind, "tipo_de_custo" => c.cost_type,
            "essencialidade" => c.essentiality, "categoria_pai_id" => c.parent_id }
        end
      end

      def documents
        workspace.documents.with_attached_file.includes(:document_extractions).order(:id).map do |d|
          blob = d.file.blob if d.file.attached?
          { "id" => d.id, "arquivo" => blob&.filename&.to_s, "tipo" => blob&.content_type,
            "tamanho_bytes" => blob&.byte_size, "situacao" => d.status, "origem" => d.source,
            "observacoes" => d.notes, "texto_lido" => d.latest_extraction&.raw_text,
            "enviado_em" => time(d.created_at) }
        end
      end

      def incoming_messages
        workspace.incoming_messages.order(:id).map do |m|
          { "data" => time(m.received_at || m.created_at), "de" => m.from_number,
            "nome_no_whatsapp" => m.push_name, "tipo" => m.kind, "texto" => m.text,
            "documento_id" => m.document_id }
        end
      end

      def outgoing_messages
        workspace.outgoing_messages.order(:id).map do |m|
          { "data" => time(m.created_at), "para" => m.to_number, "texto" => m.body, "situacao" => m.status }
        end
      end

      def agent_messages
        workspace.agent_messages.chronological.map do |m|
          { "data" => time(m.created_at), "canal" => m.channel,
            "de" => m.role == "user" ? "você" : "Aionis", "texto" => m.content }
        end
      end

      def memories
        workspace.workspace_memories.order(:id).map do |m|
          { "assunto" => m.key, "informacao" => m.value, "origem" => m.source }
        end
      end

      def bank_transactions
        workspace.bank_transactions.order(:id).map do |t|
          { "data" => t.posted_on&.iso8601, "valor" => money(t.amount_cents), "sentido" => t.direction,
            "descricao" => t.description }
        end
      end

      def accountants
        workspace.accountant_accesses.order(:id).map do |a|
          { "email" => a.email, "convidado_em" => time(a.created_at), "aceito_em" => time(a.accepted_at),
            "liberado_em" => time(a.approved_at),
            "ultimo_acesso" => time(a.last_seen_at) }
        end
      end

      def payments
        workspace.billing_payments.includes(:plan).order(:id).map do |p|
          { "data" => time(p.paid_at), "plano" => p.plan.name, "valor" => money(p.amount_cents), "situacao" => p.status }
        end
      end

      # Reais com ponto decimal ("120.00"), sem arredondamento de ponto flutuante.
      def money(cents) = cents && format("%.2f", BigDecimal(cents) / 100)
      def time(value) = value&.iso8601
    end
  end
end
