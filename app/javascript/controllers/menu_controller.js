import { Controller } from "@hotwired/stimulus"

// Menu em <details>: abre sozinho; aqui só fecha ao clicar fora ou apertar Esc.
export default class extends Controller {
  close() {
    this.element.open = false
  }

  closeOutside(event) {
    if (!this.element.contains(event.target)) this.close()
  }
}
