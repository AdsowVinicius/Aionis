# Troca variáveis de ambiente só durante o teste e devolve como estavam.
module EnvHelpers
  SMTP_KEYS = %w[SMTP_ADDRESS SMTP_PORT SMTP_USERNAME SMTP_PASSWORD SMTP_FROM].freeze

  def self.included(base)
    base.setup do
      @smtp_env = SMTP_KEYS.to_h { |key| [ key, ENV[key] ] }
      SMTP_KEYS.each { |key| ENV.delete(key) }
    end
    base.teardown { @smtp_env.each { |key, value| ENV[key] = value } }
  end
end
