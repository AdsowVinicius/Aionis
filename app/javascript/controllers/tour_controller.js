import { Controller } from "@hotwired/stimulus"

// Passo a passo do primeiro acesso: um passo por vez dentro de um <dialog>.
export default class extends Controller {
  static targets = ["step", "counter", "back", "next", "finish"]

  connect() {
    this.index = 0
    this.render()
    if (!this.element.open) this.element.showModal()
  }

  disconnect() {
    if (this.element.open) this.element.close()
  }

  next() {
    this.index = Math.min(this.index + 1, this.stepTargets.length - 1)
    this.render()
  }

  back() {
    this.index = Math.max(this.index - 1, 0)
    this.render()
  }

  render() {
    const last = this.index === this.stepTargets.length - 1
    this.stepTargets.forEach((step, i) => step.classList.toggle("hidden", i !== this.index))
    this.counterTarget.textContent = this.index + 1
    this.backTarget.classList.toggle("invisible", this.index === 0)
    this.nextTarget.classList.toggle("hidden", last)
    this.finishTarget.classList.toggle("hidden", !last)
  }
}
