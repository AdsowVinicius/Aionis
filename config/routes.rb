Rails.application.routes.draw do
  devise_for :users, controllers: { registrations: "users/registrations", sessions: "users/sessions",
                                    passwords: "users/passwords" }

  authenticated :user do
    root "dashboard#index", as: :authenticated_root
  end

  # Painel do dono: as rotas só existem para admin; para os demais é 404.
  authenticated :user, ->(user) { user.admin? } do
    namespace :admin do
      root "dashboard#show"
      resources :service_checks, only: :create
    end
  end

  # Landing pública de vendas (home#index antiga ficou sem rota; arquivos mantidos).
  root "landing#index"

  # Páginas legais — públicas e sem login (a Meta valida a URL da política de
  # privacidade na revisão do app do WhatsApp). Slug sem acento para evitar
  # URL percent-encoded; os apelidos redirecionam para a URL canônica.
  get "/politica-de-privacidade", to: "legal#privacy", as: :privacy_policy
  get "/politicas-privacidade",   to: redirect("/politica-de-privacidade")
  get "/privacidade",             to: redirect("/politica-de-privacidade")
  get "/termos-de-uso", to: "legal#terms", as: :terms

  resources :workspaces do
    scope module: :workspaces do
      # controller: 'dashboard' mantém Workspaces::DashboardController (singular)
      resource  :dashboard,             only: :show,  controller: "dashboard"
      resources :financial_transactions
      resources :categories
      resources :category_rules
      resources :counterparties
      resources :documents, only: [:index, :new, :create, :show, :destroy] do
        member do
          post  :trigger
          get   :review
          get   :file   # arquivo original, só para quem é do espaço
          post  :confirm
        end
      end
      resources :payables do
        member { patch :settle }
      end
      resources :receivables do
        member { patch :settle }
      end
      resources :alerts, only: [:index]
      resource  :analysis, only: :create, controller: "analyses"
      resources :audit_logs, only: [:index, :show]
      resources :whatsapp_channels, only: [:index] do
        post :verification_code, on: :collection
      end
      # Agente Financeiro (chat) e a memória do agente (LGPD: ver/apagar).
      resource  :chat, only: [:show, :create], controller: "chat"
      resources :agent_memories, only: [:index, :destroy]
      resources :reconciliations, only: [:index] do
        post :import, on: :collection
        post :link, on: :collection
        member do
          patch :confirm
          patch :reject
        end
      end
      # Conexão de bancos (Open Finance).
      resources :bank_connections, only: [:create, :destroy] do
        post :complete, on: :collection
        post :reconnect, on: :member
      end
      # Quem o dono convidou para acompanhar o espaço (só leitura).
      resources :accountant_accesses, only: [:index, :create, :destroy], path: "contador" do
        member do
          post :renew
          post :approve
        end
      end
      resource :settings,    only: :show
      # "Como usar": tutorial de primeiros passos.
      resource :guide, only: :show, path: "guia", controller: "guide" do
        patch :seen
        patch :hide_checklist
      end
      resource :data_export, only: :show # "Baixar meus dados" (LGPD)
      resource :billing,     only: :show, controller: "billing" do
        post :checkout
        post :refresh
        post :cancel
      end
    end
  end

  # Contador: o convite (?token=) e a área só de leitura. Fica fora de
  # /workspaces porque o contador não é membro do espaço. Na área só há GET.
  resource :accountant_invite, only: [:show, :create], path: "convite-contador"
  namespace :accountant, path: "contador" do
    resources :workspaces, only: [:index, :show], path: "" do
      resources :financial_transactions, only: :index, path: "lancamentos"
      resources :bills, only: :index, path: "contas"
      resources :documents, only: [:index, :show], path: "documentos" do
        get :file, on: :member, path: "arquivo"
      end
    end
  end

  # Webhooks públicos do WhatsApp (sem autenticação de usuário).
  # Meta Cloud: GET (verificação) + POST (eventos, validados por HMAC).
  get  "/webhooks/whatsapp/meta", to: "webhooks/whatsapp#verify",  as: :whatsapp_meta_verify
  post "/webhooks/whatsapp/meta", to: "webhooks/whatsapp#receive", as: :whatsapp_meta_webhook
  # Evolution: POST por instância (validado por token).
  post "/webhooks/whatsapp/:instance", to: "webhooks/whatsapp#create", as: :whatsapp_webhook

  # Mercado Pago: confirmação de pagamentos e assinaturas (assinado).
  post "/webhooks/mercadopago", to: "webhooks/mercadopago#receive", as: :mercadopago_webhook

  # Open Finance: avisos da Pluggy (autenticados por segredo e/ou assinatura).
  post "/webhooks/pluggy", to: "webhooks/pluggy#receive", as: :pluggy_webhook

  get "up" => "rails/health#show", as: :rails_health_check

  # Manifest do PWA (ícone, nome e cores ao "adicionar à tela de início").
  # O service-worker.js segue desligado de propósito: cache offline muda o
  # comportamento do app e merece decisão à parte.
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest, defaults: { format: :json }
end
