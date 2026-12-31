require "test_helper"

class Aionis::Whatsapp::NumberVerificationTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @victim   = workspace_for("vitima")
    @attacker = workspace_for("invasor")
  end

  teardown { Aionis::Integrations.reset! }

  def workspace_for(name)
    user = User.create!(name: name, email: "#{name}_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    Workspace.create!(name: name, kind: "empresa", owner: user)
  end

  def confirm(from, workspace)
    Aionis::Whatsapp::NumberVerification.call(from: from, text: "AIONIS #{workspace.whatsapp_verification_code}")
  end

  test "digitar o número no portal não basta para receber mensagens" do
    @attacker.update!(whatsapp_number: "5511925647469")

    assert_not @attacker.whatsapp_verified?
    assert_nil Workspace.find_by_whatsapp_number("5511925647469")
    assert_nil Workspace.find_by_whatsapp_number("551125647469")
  end

  test "cadastro pendente de terceiro não impede o dono de confirmar" do
    @attacker.update!(whatsapp_number: "551125647469")
    @victim.update!(whatsapp_number: "5511925647469")

    assert_equal :verified, confirm("551125647469", @victim).status
    assert_equal @victim, Workspace.find_by_whatsapp_number("5511925647469")
    assert_not @attacker.reload.whatsapp_verified?
  end

  test "código só vale se vier do próprio número cadastrado" do
    @attacker.update!(whatsapp_number: "5511925647469")

    assert_equal :invalid, confirm("5521988887777", @attacker).status
    assert_not @attacker.reload.whatsapp_verified?
  end

  test "código vencido não confirma" do
    @victim.update!(whatsapp_number: "5511925647469")
    message = "AIONIS #{@victim.whatsapp_verification_code}"

    travel 31.minutes do
      assert_equal :invalid, Aionis::Whatsapp::NumberVerification.call(from: "5511925647469", text: message).status
    end
  end

  test "número já confirmado não muda de dono sem ser removido antes" do
    @victim.update!(whatsapp_number: "5511925647469")
    confirm("5511925647469", @victim)
    @attacker.update!(whatsapp_number: "5511925647469")

    assert_equal :taken, confirm("5511925647469", @attacker).status
    assert_equal @victim, Workspace.find_by_whatsapp_number("5511925647469")
  end

  test "trocar o número derruba a confirmação" do
    @victim.update!(whatsapp_number: "5511925647469")
    confirm("5511925647469", @victim)

    @victim.reload.update!(whatsapp_number: "5521988887777")

    assert_not @victim.reload.whatsapp_verified?
    assert @victim.whatsapp_code_active?
  end

  test "regravar o mesmo número em outro formato mantém a confirmação" do
    @victim.update!(whatsapp_number: "5511925647469")
    confirm("5511925647469", @victim)

    @victim.reload.update!(whatsapp_number: "(11) 2564-7469")

    assert @victim.reload.whatsapp_verified?
  end

  test "salvar um número novo sobre dados antigos não herda a confirmação" do
    @attacker.update!(whatsapp_number: "5521988887777")
    stale = Workspace.find(@attacker.id)
    confirm("5521988887777", @attacker)

    stale.update!(whatsapp_number: "5511925647469")

    assert_not @attacker.reload.whatsapp_verified?
    assert_nil Workspace.find_by_whatsapp_number("5511925647469")
  end

  test "pelo webhook, a mensagem com o código confirma e responde sem passar pelo agente" do
    @victim.update!(whatsapp_number: "5511925647469")
    inbound = { "event" => "message", "type" => "text", "wa_message_id" => "V1", "from" => "551125647469",
                "text" => "aionis #{@victim.whatsapp_verification_code}" }
    fake = Object.new
    fake.define_singleton_method(:parse_inbound) do |_payload|
      Aionis::Integrations::Result.ok(provider: "meta_cloud", data: inbound)
    end
    Aionis::Integrations.override(:whatsapp, fake)

    assert_difference -> { OutgoingMessage.count } => 1 do
      assert_no_enqueued_jobs only: Aionis::Agent::WhatsappReplyJob do
        Aionis::Whatsapp::InboundProcessor.call(provider: "meta_cloud", payload: {})
      end
    end
    assert @victim.reload.whatsapp_verified?
    assert_match "Número confirmado", OutgoingMessage.last.body

    # Reentrega do mesmo webhook não responde de novo.
    assert_no_difference -> { OutgoingMessage.count } do
      Aionis::Whatsapp::InboundProcessor.call(provider: "meta_cloud", payload: {})
    end
  end
end
