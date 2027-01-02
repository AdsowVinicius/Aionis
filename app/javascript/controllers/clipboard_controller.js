import { Controller } from "@hotwired/stimulus"

// Copia um texto da tela. Se o navegador não deixar, seleciona para copiar à mão.
export default class extends Controller {
  static targets = ["source", "button"]

  async copy() {
    this.sourceTarget.select()
    try {
      await navigator.clipboard.writeText(this.sourceTarget.value)
      this.say("Copiado")
    } catch {
      this.say("Selecionado")
    }
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  say(text) {
    this.label ||= this.buttonTarget.textContent
    this.buttonTarget.textContent = text
    clearTimeout(this.timer)
    this.timer = setTimeout(() => { this.buttonTarget.textContent = this.label }, 2000)
  }
}
