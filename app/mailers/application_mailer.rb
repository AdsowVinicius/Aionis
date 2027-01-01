class ApplicationMailer < ActionMailer::Base
  default from: -> { Aionis::Mailing.from }
  layout "mailer"
end
