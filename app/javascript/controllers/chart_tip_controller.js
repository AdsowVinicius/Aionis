import { Controller } from "@hotwired/stimulus"

// Balão que mostra os números do ponto, barra ou célula sob o mouse ou o dedo.
// Cada marca leva o texto em data-tip; o controller fica no bloco do gráfico.
export default class extends Controller {
  static targets = ["tip"]

  show(event) {
    const mark = event.target.closest("[data-tip]")
    if (!mark) return this.hide()

    const tip = this.tipTarget
    tip.textContent = mark.dataset.tip
    tip.hidden = false

    const box = this.element.getBoundingClientRect()
    const half = tip.offsetWidth / 2
    const x = Math.min(Math.max(event.clientX - box.left, half), box.width - half)
    const above = event.clientY - box.top - tip.offsetHeight - 14
    tip.style.left = `${x}px`
    tip.style.top = `${above < 0 ? event.clientY - box.top + 18 : above}px`
  }

  hide() {
    this.tipTarget.hidden = true
  }
}
