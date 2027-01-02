require "test_helper"

class AccountantMailerTest < ActionMailer::TestCase
  test "o convite vai para o contador com um link que funciona" do
    owner = User.create!(name: "Ana <b>Dona</b>", email: "#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    workspace = Workspace.create!(name: "Loja & Cia", kind: "mei", owner: owner)
    access = workspace.accountant_accesses.create!(email: "contador@t.test")

    mail = AccountantMailer.invite(access)

    assert_equal [ "contador@t.test" ], mail.to
    assert_equal "Convite para acompanhar Loja & Cia no Aionis", mail.subject
    assert_no_match "<b>Dona</b>", mail.html_part.decoded
    token = CGI.unescape(mail.text_part.decoded[/token=(\S+)/, 1])
    assert_equal access, AccountantAccess.find_by_token_for(:invite, token)
  end
end
