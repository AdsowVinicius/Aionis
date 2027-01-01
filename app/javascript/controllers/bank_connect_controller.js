import { Controller } from "@hotwired/stimulus"

// Abre o componente do parceiro de Open Finance (Pluggy Connect) para conectar
// ou reconectar um banco. O script do parceiro só é carregado no clique.
export default class extends Controller {
  static values = { completeUrl: String, scriptUrl: String, sandbox: Boolean }
  static targets = ["message"]

  async open(event) {
    const button = event.currentTarget
    button.disabled = true
    this.show("Abrindo a conexão com o banco…")

    try {
      await this.loadScript()
      const data = await this.post(event.params.url)
      const Widget = window.PluggyConnect?.PluggyConnect || window.PluggyConnect
      if (typeof Widget !== "function") throw new Error("Não foi possível abrir a conexão com o banco.")

      const options = {
        connectToken: data.connect_token,
        includeSandbox: this.sandboxValue,
        onSuccess: ({ item }) => this.complete(item.id),
        // Conexão criada mas com problema (senha, código): registra para reconectar.
        onError: (error) => {
          const id = error?.data?.item?.id
          if (id) this.complete(id)
          else this.show("A conexão não foi concluída. Se você autorizou no banco, ela aparece aqui em alguns minutos.")
        },
        onClose: () => {}
      }
      if (data.update_item) options.updateItem = data.update_item

      this.show("")
      await new Widget(options).init()
    } catch (error) {
      this.show(error.message)
    } finally {
      button.disabled = false
    }
  }

  async complete(itemId) {
    this.show("Confirmando a conexão…")
    try {
      const data = await this.post(this.completeUrlValue, { item_id: itemId })
      window.location.assign(data.redirect_to)
    } catch (error) {
      this.show(error.message)
    }
  }

  async post(url, body = {}) {
    const response = await fetch(url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Accept": "application/json",
        "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content || ""
      },
      body: JSON.stringify(body)
    })
    const data = await response.json().catch(() => ({}))
    if (!response.ok) throw new Error(data.error || "Não foi possível falar com o servidor. Tente de novo.")
    return data
  }

  loadScript() {
    if (window.PluggyConnect) return Promise.resolve()

    return new Promise((resolve, reject) => {
      const script = document.createElement("script")
      script.src = this.scriptUrlValue
      script.onload = resolve
      script.onerror = () => {
        script.remove()
        reject(new Error("Não foi possível carregar o componente do banco. Verifique a internet."))
      }
      document.head.appendChild(script)
    })
  }

  show(text) {
    if (this.hasMessageTarget) this.messageTarget.textContent = text
  }
}
