# Contadores dos limites de tentativa. Em memória: o app roda em um processo só.
RATE_LIMIT_STORE = ActiveSupport::Cache::MemoryStore.new
