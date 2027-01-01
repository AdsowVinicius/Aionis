namespace :admin do
  desc "Dá acesso ao painel /admin a uma conta já criada: bin/rails admin:grant EMAIL=voce@exemplo.com"
  task grant: :environment do
    outcome = Aionis::Admin::Grant.call(ENV["EMAIL"])
    abort outcome.error unless outcome.success?

    puts "Pronto: #{outcome.user.email} agora acessa o painel em /admin."
  end
end
