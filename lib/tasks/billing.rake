namespace :billing do
  desc "Confere assinaturas e pagamentos no Mercado Pago (rodar uma vez por dia)"
  task sync: :environment do
    Aionis::Billing::Sync.all
    puts "billing:sync concluído"
  end
end
