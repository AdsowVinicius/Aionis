# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Falha passageira do provedor (rede, limite de chamadas, erro 5xx): o job
    # tenta de novo.
    class TransientError < StandardError
      def self.check!(result)
        return result if result.success? || result.unavailable?

        status = result.data["http_status"]
        raise new(result.message) if status && ([ 0, 408, 429 ].include?(status) || status >= 500)

        result
      end
    end
  end
end
