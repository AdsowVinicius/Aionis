namespace :billing do
  desc "Confere assinaturas e pagamentos no Mercado Pago (rodar uma vez por dia)"
  task sync: :environment do
    Aionis::Billing::Sync.all
    # Períodos que venceram: encerra conexões bancárias que o plano não cobre mais.
    Aionis::OpenFinance::Enforcer.all
    puts "billing:sync concluído"
  end

  desc "Libera um plano sem cobrança: bin/rails billing:cortesia EMAIL=a@b.com PLANO=mei [DIAS=365] [ESPACO=id]"
  task cortesia: :environment do
    user = User.find_by(email: ENV["EMAIL"].to_s.strip.downcase) or abort "Conta não encontrada."
    spaces = user.owned_workspaces.order(:id)
    space = ENV["ESPACO"] ? spaces.find_by(id: ENV["ESPACO"]) : (spaces.sole if spaces.count == 1)
    abort "Informe ESPACO=id. Espaços desta conta: #{spaces.map(&:id).join(', ')}" unless space

    outcome = Aionis::Billing::Courtesy.call(workspace: space, plan: Plan.find_by(slug: ENV["PLANO"]), days: ENV.fetch("DIAS", 365))
    abort outcome.error if outcome.error

    puts "cortesia=sim espaco=#{space.id} plano=#{outcome.subscription.plan.slug} ate=#{outcome.subscription.ends_at.to_date}"
  end
end
