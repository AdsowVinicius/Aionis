require "net/smtp"

# "Esqueci minha senha". Sem e-mail configurado (Aionis::Mailing) a tela avisa e
# mostra o suporte, em vez de dizer que enviou. O limite por IP impede que
# alguém use o formulário para lotar a caixa de outra pessoa.
class Users::PasswordsController < Devise::PasswordsController
  # O que o envio por SMTP levanta quando o servidor recusa ou não responde.
  DELIVERY_ERRORS = [ Net::SMTPError, IOError, SocketError, SystemCallError,
                      OpenSSL::SSL::SSLError, Timeout::Error ].freeze

  rate_limit to: 5, within: 1.hour, only: :create, store: RATE_LIMIT_STORE,
             with: -> { redirect_to new_user_password_path, alert: "Muitas tentativas. Tente de novo em uma hora." }

  def create
    unless Aionis::Mailing.configured?
      return redirect_to new_user_password_path, alert: "O envio de e-mail está em ativação. Nada foi enviado."
    end

    super
  rescue *DELIVERY_ERRORS => e
    # Só a classe: a mensagem do servidor pode trazer o endereço do cliente.
    Rails.logger.error("[Mailing] falha ao enviar a recuperação de senha: #{e.class}")
    redirect_to new_user_password_path,
                alert: "Não foi possível enviar o e-mail agora. Tente mais tarde ou fale com o suporte: #{Aionis::Support.email}"
  end
end
