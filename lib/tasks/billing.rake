namespace :billing do
  desc "Confere assinaturas e pagamentos no Mercado Pago (rodar uma vez por dia)"
  task sync: :environment do
    Aionis::Billing::Sync.all
    # Períodos que venceram: encerra conexões bancárias que o plano não cobre mais.
    Aionis::OpenFinance::Enforcer.all
    puts "billing:sync concluído"
  end
end
