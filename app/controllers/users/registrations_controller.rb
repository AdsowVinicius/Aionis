# Cadastro do Devise com freio: criar contas em série é o jeito de gastar o
# teste grátis (e o caixa) várias vezes. O limite é folgado porque operadoras de
# celular dividem o mesmo IP entre muita gente.
class Users::RegistrationsController < Devise::RegistrationsController
  rate_limit to: 5, within: 1.hour, only: :create, store: RATE_LIMIT_STORE,
             with: -> { redirect_to new_user_registration_path, alert: "Muitas tentativas. Tente de novo em uma hora." }
end
