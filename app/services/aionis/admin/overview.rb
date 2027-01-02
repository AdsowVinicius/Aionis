# frozen_string_literal: true

module Aionis
  module Admin
    # Dados do painel do dono: quem entrou, quem pagou e o que está fora do ar.
    # De propósito, nada de documentos, lançamentos, CPF/CNPJ ou telefone dos
    # clientes: o painel é para operar as vendas, não para olhar a vida de ninguém.
    class Overview
      LIMIT = 100
      FAILED_LIMIT = 20
      SERVICE_LABELS = { "whatsapp" => "WhatsApp", "ai" => "Inteligência artificial" }.freeze

      Service = Struct.new(:name, :label, :check, keyword_init: true)
      TrialRow = Struct.new(:subscription, :documents, :messages, keyword_init: true)
      TrialUsage = Struct.new(:active, :documents, :messages, :message_budget, :rows, keyword_init: true)
      FailedJob = Struct.new(:class_name, :queue_name, :error_class, :failed_at, keyword_init: true)
      FailedJobs = Struct.new(:total, :jobs, keyword_init: true)

      def users_total = User.count
      def workspaces_total = Workspace.count

      def users
        User.includes(:owned_workspaces).order(created_at: :desc, id: :desc).limit(LIMIT)
      end

      def subscriptions_total = Subscription.count

      def subscriptions
        Subscription.includes(:plan, workspace: :owner).order(created_at: :desc, id: :desc).limit(LIMIT)
      end

      def payments
        BillingPayment.includes(:plan, workspace: :owner).order(created_at: :desc, id: :desc).limit(LIMIT)
      end

      def pending_checkouts
        BillingCheckout.pending.includes(:plan, workspace: :owner).order(created_at: :desc, id: :desc).limit(LIMIT)
      end

      # Consumo do teste grátis no mês. A linha mostra o espaço em teste ainda
      # válido ou que gastou algo no mês.
      def trial_usage
        counts = Aionis::Billing::Access.trial_usage_this_month.group(:billed_workspace_id, :kind).count
        running = Subscription.trial.where("trial_ends_at > ?", Time.current)
        listed = running.or(Subscription.trial.where(workspace_id: counts.keys.map(&:first)))
                        .includes(workspace: :owner).order(trial_ends_at: :desc).limit(LIMIT)

        TrialUsage.new(
          active: running.count,
          documents: total_of(counts, "documents"),
          messages: total_of(counts, "messages"),
          message_budget: Aionis::Billing.config["trial_budget_messages_month"],
          rows: listed.map do |sub|
            TrialRow.new(subscription: sub,
                         documents: counts.fetch([ sub.workspace_id, "documents" ], 0),
                         messages: counts.fetch([ sub.workspace_id, "messages" ], 0))
          end
        )
      end

      # check = nil quando o serviço ainda não foi conferido.
      def services
        checks = ServiceCheck.all.index_by(&:name)
        ServiceCheck::NAMES.map do |name|
          Service.new(name: name, label: SERVICE_LABELS.fetch(name, name), check: checks[name])
        end
      end

      # nil quando a fila (Solid Queue) ainda não tem as tabelas neste banco.
      # Só o nome da tarefa e o tipo do erro: a mensagem e os argumentos podem
      # carregar dado de cliente.
      def failed_jobs
        model = SolidQueue::FailedExecution
        return unless model.with_connection { |c| c.table_exists?(model.table_name) }

        jobs = model.includes(:job).order(created_at: :desc, id: :desc).limit(FAILED_LIMIT).map do |failed|
          FailedJob.new(class_name: failed.job&.class_name, queue_name: failed.job&.queue_name,
                        error_class: failed.error.to_h["exception_class"], failed_at: failed.created_at)
        end
        FailedJobs.new(total: model.count, jobs: jobs)
      end

      private

      def total_of(counts, kind) = counts.sum { |(_, k), n| k == kind ? n : 0 }
    end
  end
end
