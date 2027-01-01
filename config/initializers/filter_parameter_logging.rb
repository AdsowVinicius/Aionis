# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :apikey, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,

  # Dados pessoais (LGPD). Casam por parte do nome da chave: ":number" também
  # esconde from_number, whatsapp_number, phone_number_id.
  # Telefone e identificadores do WhatsApp (Meta e Evolution)
  :telefone, :phone, :number, :numero, :wa_id, :from, :recipient, :sender, :jid, :participant, :contacts,
  # Conteúdo de mensagens, lançamentos e arquivos. :entry é o corpo do webhook da Meta.
  :body, :mensagem, :message, :texto, :text, :conversation, :caption, :content, :entry, :payload,
  :description, :descricao, :notes, :file,
  # Identificação
  :tax_id, :cpf, :cnpj, :name, :nome,
  # Busca livre (?q=)
  /\Aq\z/
]

# Argumentos de e-mail (destinatário, link de senha) também não vão para o log.
Rails.application.config.after_initialize do
  ActionMailer::MailDeliveryJob.log_arguments = false
end
