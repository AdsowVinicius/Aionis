import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["panel", "overlay"]

  open() {
    this.panelTarget.classList.remove("-translate-x-full")
    this.overlayTarget.classList.remove("hidden")
    document.body.classList.add("overflow-hidden", "md:overflow-auto")
  }

  close() {
    this.panelTarget.classList.add("-translate-x-full")
    this.overlayTarget.classList.add("hidden")
    document.body.classList.remove("overflow-hidden", "md:overflow-auto")
  }

  // No computador o menu encolhe para os ícones e devolve espaço à tela.
  collapse() {
    const collapsed = this.element.dataset.collapsed !== "true"
    this.element.dataset.collapsed = collapsed
    document.cookie = `menu=${collapsed ? "recolhido" : "aberto"}; path=/; max-age=31536000; samesite=lax`
  }

  toggle() {
    this.panelTarget.classList.contains("-translate-x-full") ? this.open() : this.close()
  }
}
