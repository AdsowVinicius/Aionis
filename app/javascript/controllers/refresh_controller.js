import { Controller } from "@hotwired/stimulus"

// Recarrega a página enquanto o documento está sendo lido.
export default class extends Controller {
  connect() {
    this.timer = setTimeout(() => window.Turbo.visit(window.location.href, { action: "replace" }), 2000)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
