require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :local

  # O TLS termina no proxy (nginx na VPS), que também faz o redirect de http para https.
  config.assume_ssl = true

  # Cookies marcados como Secure e cabeçalho Strict-Transport-Security.
  config.force_ssl = true

  # HSTS só para o próprio host: não prende outros subdomínios ao https.
  config.ssl_options = { hsts: { subdomains: false } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  # config.cache_store = :mem_cache_store

  # Fila persistente no banco principal: as tarefas sobrevivem a reinícios.
  # O supervisor roda dentro do próprio Puma (config/puma.rb).
  config.active_job.queue_adapter = :solid_queue

  # E-mail (recuperação de senha). Liga com SMTP_ADDRESS e companhia; sem isso
  # o app avisa que o envio está em ativação (Aionis::Mailing).
  # APP_HOST só é preciso se o domínio for outro que o de config/aionis/legal.yml.
  mail_host = ENV["APP_HOST"].presence ||
              YAML.load_file(File.expand_path("../aionis/legal.yml", __dir__))["domain"]
  config.action_mailer.default_url_options = { host: mail_host, protocol: "https" }

  if ENV["SMTP_ADDRESS"].present?
    smtp_port = ENV["SMTP_PORT"].presence&.to_i || 587

    config.action_mailer.delivery_method = :smtp
    config.action_mailer.raise_delivery_errors = true
    config.action_mailer.smtp_settings = {
      address: ENV["SMTP_ADDRESS"],
      port: smtp_port,
      domain: mail_host,
      open_timeout: 5,
      read_timeout: 10,
      # 465 já nasce criptografada; as outras portas exigem STARTTLS.
      **(smtp_port == 465 ? { tls: true } : { enable_starttls: :always }),
      **(ENV["SMTP_USERNAME"].present? ? { user_name: ENV["SMTP_USERNAME"], password: ENV["SMTP_PASSWORD"],
                                           authentication: :plain } : {})
    }
  else
    config.action_mailer.perform_deliveries = false
  end

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  #
  # Skip DNS rebinding protection for the default health check endpoint.
  # config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
