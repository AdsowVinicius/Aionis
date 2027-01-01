require "test_helper"

# Página e app não prometem o que está fora do ar.
class Aionis::ServiceHealthTest < ActiveSupport::TestCase
  class Dead < Aionis::Integrations::BaseProvider
    def health = Aionis::Integrations::Result.error(provider: "fake", message: "token vencido")
  end

  class Alive < Aionis::Integrations::BaseProvider
    def health = Aionis::Integrations::Result.ok(provider: "fake", data: {})
  end

  teardown { Aionis::Integrations.reset! }

  test "sem conferência nenhuma, vale como no ar" do
    assert ServiceCheck.live?(:whatsapp)
  end

  test "guarda quem responde e quem não, e o motivo" do
    Aionis::Integrations.override(:whatsapp, Dead.new)
    Aionis::Integrations.override(:ai, Alive.new)

    Aionis::ServiceHealth.refresh!

    assert_not ServiceCheck.live?(:whatsapp)
    assert_equal "token vencido", ServiceCheck.find_by!(name: "whatsapp").detail
    assert ServiceCheck.live?(:ai)
  end

  test "volta sozinho quando o serviço volta a responder" do
    Aionis::Integrations.override(:whatsapp, Dead.new)
    Aionis::Integrations.override(:ai, Alive.new)
    Aionis::ServiceHealth.refresh!
    Aionis::Integrations.override(:whatsapp, Alive.new)

    Aionis::ServiceHealth.refresh!

    assert ServiceCheck.live?(:whatsapp)
    assert_nil ServiceCheck.find_by!(name: "whatsapp").detail
  end
end
