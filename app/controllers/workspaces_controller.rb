class WorkspacesController < ApplicationController
  before_action :set_workspace, only: [:show, :edit, :update, :destroy]
  before_action :require_room, only: [:new, :create]

  def index
    @workspaces = current_user.workspaces.order(:name)
  end

  def show
    redirect_to workspace_dashboard_path(@workspace)
  end

  def new
    # Quem clicou num plano na página de vendas já chega com o perfil marcado.
    segment = Plan.find_by(slug: session[:chosen_plan])&.segment
    @workspace = Workspace.new(kind: segment)
  end

  def create
    @workspace = Workspace.new(workspace_params)
    @workspace.owner = current_user
    # A vaga é conferida de novo com a conta travada: dois envios juntos não criam dois.
    saved = current_user.with_lock do
      next :full if Aionis::Billing.enabled? && !Aionis::Billing::Allowance.new(current_user).room?

      @workspace.save
    end
    return require_room if saved == :full

    if saved
      Aionis::Billing::Trial.ensure!(@workspace) if Aionis::Billing.enabled?
      if (main = Aionis::Billing.enabled? && Aionis::Billing::Access.new(@workspace).included_in)
        session.delete(:chosen_plan)
        return redirect_to workspace_dashboard_path(@workspace),
                           notice: "Espaço criado. Ele usa o mesmo plano de #{main.name}."
      end
      # O cadastro termina na escolha do plano: o clicado na venda ou o do tipo do espaço.
      chosen = session.delete(:chosen_plan)
      chosen = nil unless Plan.find_by(slug: chosen)&.available_to?(@workspace.kind)
      chosen ||= Aionis::Billing::Trial::PLAN_FOR_KIND[@workspace.kind] if Aionis::Billing.enabled?
      target = chosen ? workspace_billing_path(@workspace, plan: chosen) : workspace_dashboard_path(@workspace)
      redirect_to target, notice: "Workspace criado com sucesso."
    else
      render :new, status: :unprocessable_entity
    end
  end

  # A edição mora nas Configurações do espaço.
  def edit
    redirect_to workspace_settings_path(@workspace)
  end

  def update
    # O formulário da tela WhatsApp manda só o número: volta para ela.
    from_whatsapp = workspace_params.keys == [ "whatsapp_number" ]

    back = from_whatsapp ? workspace_whatsapp_channels_path(@workspace) : workspace_settings_path(@workspace)

    if @workspace.update(workspace_params)
      redirect_to back, notice: "Alterações salvas."
    else
      redirect_to back, alert: @workspace.errors.full_messages.to_sentence
    end
  end

  def destroy
    unless @workspace.owner_id == current_user.id
      return redirect_to workspaces_path, alert: "Só o dono pode remover este espaço."
    end

    if @workspace.destroy
      redirect_to workspaces_path, notice: "Workspace removido."
    else
      redirect_to workspaces_path, alert: @workspace.errors.full_messages.to_sentence
    end
  end

  private

  # Cada plano inclui uma quantidade de espaços.
  def require_room
    return unless Aionis::Billing.enabled?

    allowance = Aionis::Billing::Allowance.new(current_user)
    return if allowance.room?

    main = allowance.main&.workspace || current_user.owned_workspaces.order(:created_at).first
    redirect_to workspace_billing_path(main),
                alert: "Seu plano inclui #{helpers.pluralize(allowance.limit, "espaço", "espaços")}. " \
                       "Para criar outro, mude para um plano maior."
  end

  def set_workspace
    @workspace = current_user.workspaces.find(params[:id])
  end

  def workspace_params
    params.require(:workspace).permit(:name, :kind, :tax_id, :whatsapp_number)
  end
end
