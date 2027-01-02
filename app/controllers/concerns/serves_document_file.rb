# Entrega o arquivo original de um documento pelo próprio app, sem link público.
# Quem chama já conferiu que o documento é de um espaço que a pessoa pode ver.
module ServesDocumentFile
  # Só estes abrem no navegador. XML e o resto baixam: um XML pode carregar
  # script, e ele rodaria no domínio do app.
  INLINE_CONTENT_TYPES = %w[application/pdf image/jpeg image/png].freeze

  private

  def send_document_file(document)
    attachment = document.file
    return head :not_found unless attachment.attached?

    blob = attachment.blob
    inline = params[:disposition] != "attachment" && blob.content_type.in?(INLINE_CONTENT_TYPES)
    response.headers["Cache-Control"] = "private, no-store"
    send_data blob.download, filename: blob.filename.to_s, type: blob.content_type,
                             disposition: inline ? "inline" : "attachment"
  rescue ActiveStorage::FileNotFoundError
    head :not_found
  end
end
