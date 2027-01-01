# Landing page pública (página de vendas). Controller FINO: preços e limites vêm
# de config/aionis/plans.yml — os mesmos que o app cobra.
# Usuário logado nem chega aqui: a rota `authenticated :user` intercepta o root.
class LandingController < ApplicationController
  skip_before_action :authenticate_user!

  layout "landing"

  def index
    @plans               = YAML.load_file(Rails.root.join("config", "aionis", "plans.yml"))
    @founder_slots_total = Aionis::Billing.config["founder_slots"]
    @founder_slots_left  = Aionis::Billing.founder_slots_left
    @billing_enabled     = Aionis::Billing.enabled?
    # o mesmo contato e CNPJ públicos da política de privacidade
    legal = YAML.load_file(Rails.root.join("config", "aionis", "legal.yml"))
    @contact_email  = legal["contact_email"]
    @company_tax_id = legal["company_tax_id"]
  end
end
