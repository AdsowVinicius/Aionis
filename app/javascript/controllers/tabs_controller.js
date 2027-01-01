import { Controller } from "@hotwired/stimulus"

// Abas sem recarregar a página. Cada aba é um link (?aba=nome), então funciona
// sem JavaScript e dá para mandar alguém direto para uma aba.
export default class extends Controller {
  static targets = ["tab", "panel"]

  select(event) {
    if (event.metaKey || event.ctrlKey || event.shiftKey) return

    event.preventDefault()
    this.show(event.params.name)
    this.element.querySelector("[role=tablist]").scrollIntoView({ block: "nearest" })
  }

  // Setas esquerda e direita andam entre as abas, como o teclado espera.
  move(event) {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key]
    if (!step) return

    event.preventDefault()
    const tabs = this.tabTargets
    const next = tabs[(tabs.indexOf(event.currentTarget) + step + tabs.length) % tabs.length]
    next.focus()
    this.show(next.dataset.tabsNameParam)
  }

  show(name) {
    this.tabTargets.forEach((tab) => {
      const active = tab.dataset.tabsNameParam === name
      tab.setAttribute("aria-selected", active)
      tab.tabIndex = active ? 0 : -1
    })
    this.panelTargets.forEach((panel) => (panel.hidden = panel.dataset.name !== name))

    const url = new URL(window.location.href)
    url.searchParams.set("aba", name)
    url.hash = ""
    window.history.replaceState(window.history.state, "", url)
  }
}
