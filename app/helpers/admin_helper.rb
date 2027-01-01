module AdminHelper
  SUBSCRIPTION_LABELS = {
    "trial" => "Teste grátis", "active" => "Ativa", "past_due" => "Pagamento em atraso",
    "canceled" => "Cancelada", "expired" => "Sem assinatura"
  }.freeze
  PAYMENT_LABELS = { "approved" => "Aprovado", "refunded" => "Devolvido" }.freeze
  METHOD_LABELS = { "card" => "Cartão", "pix" => "Pix ou boleto" }.freeze

  def admin_date(time) = time ? time.strftime("%d/%m/%Y") : "—"
  def admin_time(time) = time ? time.strftime("%d/%m/%Y %H:%M") : "—"

  def subscription_label(subscription)
    return "Teste encerrado" if subscription.trial? && !subscription.access?

    SUBSCRIPTION_LABELS.fetch(subscription.status, subscription.status)
  end

  # Até quando vale: fim do teste ou do período pago.
  def subscription_end(subscription)
    subscription.trial? ? subscription.trial_ends_at : subscription.ends_at
  end

  def payment_label(payment) = PAYMENT_LABELS.fetch(payment.status, payment.status)
  def method_label(checkout) = METHOD_LABELS.fetch(checkout.payment_method, checkout.payment_method)
end
