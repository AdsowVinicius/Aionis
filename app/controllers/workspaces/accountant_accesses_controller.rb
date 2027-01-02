module Workspaces
  # "Contador": o dono convida, libera quem aceitou e tira o acesso.
  class AccountantAccessesController < Workspaces::BaseController
    before_action :require_owner
    before_action :set_access, only: %i[renew approve destroy]

    # Cada convite manda e-mail para um endereço qualquer: sem freio viraria spam.
    rate_limit to: 10, within: 1.hour, only: %i[create renew], store: RATE_LIMIT_STORE,
               by: -> { current_user.id },
               with: -> { redirect_to workspace_accountant_accesses_path(current_workspace), alert: "Muitos convites seguidos. Tente de novo em uma hora." }

    def index
      @access = AccountantAccess.new
      load_accesses
    end

    def create
      @access = AccountantAccess.new(workspace: current_workspace, email: params.expect(accountant_access: [ :email ])[:email])

      if @access.save
        redirect_to workspace_accountant_accesses_path(current_workspace), notice: deliver(@access)
      else
        load_accesses
        render :index, status: :unprocessable_entity
      end
    end

    def renew
      if @access.accepted?
        return redirect_to workspace_accountant_accesses_path(current_workspace), alert: "Este contador já aceitou o convite."
      end

      @access.renew!
      redirect_to workspace_accountant_accesses_path(current_workspace), notice: deliver(@access)
    end

    def approve
      if @access.approve!
        redirect_to workspace_accountant_accesses_path(current_workspace), notice: "Acesso liberado para #{@access.user.name}."
      else
        redirect_to workspace_accountant_accesses_path(current_workspace), alert: "Este convite ainda não foi aceito ou já foi liberado."
      end
    end

    def destroy
      @access.destroy!
      redirect_to workspace_accountant_accesses_path(current_workspace), status: :see_other,
                  notice: "Acesso removido. Essa pessoa não vê mais nada deste espaço."
    end

    private

    def require_owner
      return if current_workspace.owner_id == current_user.id

      redirect_to workspace_dashboard_path(current_workspace), alert: "Só o dono do espaço cuida do acesso do contador."
    end

    def set_access
      @access = current_workspace.accountant_accesses.find(params[:id])
    end

    def load_accesses
      @accesses = current_workspace.accountant_accesses.includes(:user).order(:created_at).to_a
    end

    # Sem e-mail configurado, não finge que enviou: o link fica na tela.
    def deliver(access)
      return "Convite criado. Copie o link abaixo e mande para o contador." unless Aionis::Mailing.configured?

      AccountantMailer.invite(access).deliver_later
      "Convite enviado por e-mail. Se preferir, copie o link abaixo e mande por WhatsApp."
    end
  end
end
