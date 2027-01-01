module Workspaces
  # "Analisar com IA": comentário sobre um aviso ou sobre a saúde financeira.
  class AnalysesController < Workspaces::BaseController
    rate_limit to: 10, within: 1.minute, only: :create

    def create
      subject, numbers = subject_and_numbers
      @review = Aionis::Analytics::AiReview.new(current_workspace, subject: subject, numbers: numbers).call

      respond_to do |format|
        format.turbo_stream
        format.html do
          redirect_back fallback_location: workspace_dashboard_path(current_workspace),
                        notice: @review.ok ? @review.text : @review.message
        end
      end
    end

    private

    def subject_and_numbers
      key = Aionis::Analytics::FocusAnalysis::ALL.find { |k| k.to_s == params[:foco] }
      return health_review unless key

      focus = Aionis::Analytics::FocusAnalysis.new(current_workspace, key, category_id: params[:category_id],
                                                                          counterparty_id: params[:counterparty_id]).call
      # O título de alguns focos traz o nome do cliente: para a IA vai só o tema.
      [ focus.title.split(":").first, focus.numbers ]
    end

    # Rótulo, pontos e motivo de cada parte. A "ação" fica de fora: pode citar
    # a descrição de um lançamento.
    def health_review
      health = Aionis::Analytics::HealthScore.new(current_workspace).call
      numbers = { "nota_de_saude_0_a_100" => health.score }
      health.factors.each { |f| numbers[f[:label]] = "#{f[:points]} de #{f[:max]} pontos. #{f[:reason]}" }
      [ "Saúde financeira", health.score ? numbers : {} ]
    end
  end
end
