class AccountantMailer < ApplicationMailer
  def invite(access)
    @access    = access
    @workspace = access.workspace
    @url       = accountant_invite_url(token: access.invite_token)

    mail to: access.email, subject: "Convite para acompanhar #{@workspace.name.truncate(60)} no Aionis"
  end
end
