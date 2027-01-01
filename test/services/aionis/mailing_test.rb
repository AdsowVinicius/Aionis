require "test_helper"
require_relative "../../support/env_helpers"

class Aionis::MailingTest < ActiveSupport::TestCase
  include EnvHelpers

  test "só está configurado com servidor SMTP" do
    assert_not Aionis::Mailing.configured?

    ENV["SMTP_ADDRESS"] = "smtp.test"
    assert Aionis::Mailing.configured?
  end

  test "usuário sem senha é configuração pela metade" do
    ENV["SMTP_ADDRESS"] = "smtp.test"
    ENV["SMTP_USERNAME"] = "contato@t.test"
    assert_not Aionis::Mailing.configured?

    ENV["SMTP_PASSWORD"] = "segredo"
    assert Aionis::Mailing.configured?
  end

  test "remetente é SMTP_FROM e, sem ele, o e-mail de contato" do
    assert_equal Aionis::Support.email, Aionis::Mailing.from

    ENV["SMTP_FROM"] = "nao-responda@t.test"
    assert_equal "nao-responda@t.test", Aionis::Mailing.from
  end
end
