# Login do Devise com limite de tentativas por IP (o bloqueio por conta é o
# :lockable do User).
class Users::SessionsController < Devise::SessionsController
  rate_limit to: 10, within: 3.minutes, only: :create, store: RATE_LIMIT_STORE,
             with: -> { redirect_to new_user_session_path, alert: "Muitas tentativas. Aguarde alguns minutos." }
end
