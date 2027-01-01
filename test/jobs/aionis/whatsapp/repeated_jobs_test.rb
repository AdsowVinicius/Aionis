require "test_helper"

# A fila pode devolver uma tarefa interrompida por um reinício: rodar de novo
# não pode repetir documento, lançamento nem mensagem.
class Aionis::Whatsapp::RepeatedJobsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  class FakeMedia
    def download_media(_media, credentials: nil)
      Aionis::Integrations::Result.ok(provider: "meta_cloud", data: {
        "bytes" => Rails.root.join("test/fixtures/files/sample.png").binread,
        "mimetype" => "image/png", "filename" => "nota.png", "url" => "https://meta.test/m1"
      })
    end

    def mark_as_read(message_id:, credentials: nil)
      Aionis::Integrations::Result.ok(provider: "meta_cloud")
    end
  end

  class UnreachableMedia
    def download_media(_media, credentials: nil) = raise(Net::ReadTimeout)
  end

  setup do
    user = User.create!(name: "R", email: "rep_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "empresa", owner: user)
    @channel = @workspace.workspace_channels.create!(provider: "meta_cloud", status: "connected")
    @incoming = @channel.incoming_messages.create!(
      workspace: @workspace, wa_message_id: "IMG1", kind: "image", from_number: "5511888",
      status: "received", mime_type: "image/png", payload: { "media" => { "id" => "m1" } }
    )
  end

  teardown { Aionis::Integrations.reset! }

  test "download repetido não cria outro documento, só retoma a leitura pendente" do
    Aionis::Integrations.override(:whatsapp, FakeMedia.new)

    assert_difference -> { Document.count }, 1 do
      2.times { Aionis::Whatsapp::DownloadMediaJob.perform_now(@incoming.id) }
    end
    assert_enqueued_jobs 2, only: ProcessDocumentJob

    @incoming.reload.document.update!(status: "review")
    assert_no_enqueued_jobs(only: ProcessDocumentJob) do
      Aionis::Whatsapp::DownloadMediaJob.perform_now(@incoming.id)
    end
  end

  test "falha de rede no download é repetida" do
    Aionis::Integrations.override(:whatsapp, UnreachableMedia.new)

    assert_enqueued_with(job: Aionis::Whatsapp::DownloadMediaJob, args: [ @incoming.id ]) do
      Aionis::Whatsapp::DownloadMediaJob.perform_now(@incoming.id)
    end
  end

  test "aviso de leitura ruim sai uma vez só por mensagem" do
    Aionis::Integrations.override(:whatsapp, FakeMedia.new)
    Aionis::Whatsapp::DownloadMediaJob.perform_now(@incoming.id)
    document_id = @incoming.reload.document_id

    assert_difference -> { OutgoingMessage.count }, 1 do
      2.times { Aionis::Whatsapp::AutoConfirmJob.perform_now(document_id) }
    end
  end
end
