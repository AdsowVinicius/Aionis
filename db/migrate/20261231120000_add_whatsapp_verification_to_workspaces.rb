# O número de WhatsApp passa a valer só depois de comprovada a posse (a pessoa
# envia, do próprio aparelho, o código mostrado no portal). Números já
# cadastrados ficam NÃO verificados de propósito: não há como saber quem os
# digitou. Cada cliente precisa confirmar uma vez.
class AddWhatsappVerificationToWorkspaces < ActiveRecord::Migration[8.1]
  def change
    add_column :workspaces, :whatsapp_key, :string
    add_column :workspaces, :whatsapp_verified_at, :datetime
    add_column :workspaces, :whatsapp_verification_code, :string
    add_column :workspaces, :whatsapp_verification_sent_at, :datetime

    remove_index :workspaces, :whatsapp_number, unique: true, where: "(whatsapp_number IS NOT NULL)"
    # whatsapp_key ignora o 9º dígito: as duas formas do número são o mesmo dono.
    add_index :workspaces, :whatsapp_key, unique: true,
              where: "(whatsapp_verified_at IS NOT NULL)", name: "index_workspaces_on_verified_whatsapp_key"
  end
end
