# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2027_01_02_120000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "accountant_accesses", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "user_id"
    t.string "email", null: false
    t.datetime "expires_at", null: false
    t.datetime "accepted_at"
    t.datetime "approved_at"
    t.datetime "last_seen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_accountant_accesses_on_user_id"
    t.index ["workspace_id", "email"], name: "index_accountant_accesses_on_workspace_id_and_email", unique: true
    t.index ["workspace_id", "user_id"], name: "index_accountant_accesses_on_workspace_id_and_user_id", unique: true, where: "(user_id IS NOT NULL)"
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "agent_messages", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "channel", default: "portal", null: false
    t.string "role", null: false
    t.text "content", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "channel", "created_at"], name: "idx_on_workspace_id_channel_created_at_6a370f4b95"
    t.index ["workspace_id"], name: "index_agent_messages_on_workspace_id"
  end

  create_table "ai_interactions", force: :cascade do |t|
    t.bigint "workspace_id"
    t.bigint "financial_transaction_id"
    t.bigint "document_id"
    t.string "kind", default: "classification", null: false
    t.string "provider", null: false
    t.string "model"
    t.text "prompt"
    t.text "response"
    t.integer "tokens_input", default: 0, null: false
    t.integer "tokens_output", default: 0, null: false
    t.decimal "cost_cents", precision: 12, scale: 4, default: "0.0", null: false
    t.integer "duration_ms"
    t.integer "confidence"
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["financial_transaction_id"], name: "index_ai_interactions_on_financial_transaction_id"
    t.index ["provider"], name: "index_ai_interactions_on_provider"
    t.index ["workspace_id", "created_at"], name: "index_ai_interactions_on_workspace_id_and_created_at"
  end

  create_table "audit_logs", force: :cascade do |t|
    t.bigint "workspace_id"
    t.bigint "user_id"
    t.bigint "document_id"
    t.bigint "financial_transaction_id"
    t.string "auditable_type"
    t.bigint "auditable_id"
    t.string "action", null: false
    t.string "origin", null: false
    t.text "reason"
    t.string "provider"
    t.integer "confidence"
    t.string "summary"
    t.jsonb "before_data", default: {}, null: false
    t.jsonb "after_data", default: {}, null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["auditable_type", "auditable_id"], name: "index_audit_logs_on_auditable_type_and_auditable_id"
    t.index ["document_id"], name: "index_audit_logs_on_document_id"
    t.index ["financial_transaction_id"], name: "index_audit_logs_on_financial_transaction_id"
    t.index ["user_id"], name: "index_audit_logs_on_user_id"
    t.index ["workspace_id", "action"], name: "index_audit_logs_on_workspace_id_and_action"
    t.index ["workspace_id", "created_at"], name: "index_audit_logs_on_workspace_id_and_created_at"
    t.index ["workspace_id", "origin"], name: "index_audit_logs_on_workspace_id_and_origin"
  end

  create_table "bank_accounts", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "consent_id"
    t.string "external_id", null: false
    t.string "name"
    t.string "institution"
    t.string "branch"
    t.string "number"
    t.string "kind"
    t.string "currency", default: "BRL", null: false
    t.bigint "balance_cents"
    t.datetime "last_synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source", default: "open_finance", null: false
    t.string "bank_code"
    t.string "ofx_ref"
    t.index ["consent_id", "external_id"], name: "index_bank_accounts_on_consent_id_and_external_id", unique: true
    t.index ["consent_id"], name: "index_bank_accounts_on_consent_id"
    t.index ["workspace_id", "external_id"], name: "index_bank_accounts_imported_unique", unique: true, where: "(consent_id IS NULL)"
    t.index ["workspace_id", "ofx_ref"], name: "index_bank_accounts_on_workspace_id_and_ofx_ref", unique: true, where: "(ofx_ref IS NOT NULL)"
    t.index ["workspace_id"], name: "index_bank_accounts_on_workspace_id"
  end

  create_table "bank_transactions", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "bank_account_id", null: false
    t.bigint "financial_transaction_id"
    t.string "external_id", null: false
    t.bigint "amount_cents", null: false
    t.string "direction", null: false
    t.date "posted_on"
    t.text "description"
    t.jsonb "raw", default: {}, null: false
    t.string "reconciliation_status", default: "pending", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "ofx_key"
    t.string "api_key"
    t.index ["bank_account_id", "api_key"], name: "index_bank_transactions_on_bank_account_id_and_api_key", unique: true, where: "(api_key IS NOT NULL)"
    t.index ["bank_account_id", "external_id"], name: "index_bank_transactions_on_bank_account_id_and_external_id", unique: true
    t.index ["bank_account_id", "ofx_key"], name: "index_bank_transactions_on_bank_account_id_and_ofx_key", unique: true, where: "(ofx_key IS NOT NULL)"
    t.index ["bank_account_id"], name: "index_bank_transactions_on_bank_account_id"
    t.index ["financial_transaction_id"], name: "index_bank_transactions_on_financial_transaction_id"
    t.index ["reconciliation_status"], name: "index_bank_transactions_on_reconciliation_status"
    t.index ["workspace_id"], name: "index_bank_transactions_on_workspace_id"
  end

  create_table "billing_checkouts", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "subscription_id", null: false
    t.bigint "plan_id", null: false
    t.string "payment_method", null: false
    t.integer "amount_cents", null: false
    t.string "status", default: "pending", null: false
    t.string "provider_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["plan_id"], name: "index_billing_checkouts_on_plan_id"
    t.index ["provider_id"], name: "index_billing_checkouts_on_provider_id"
    t.index ["subscription_id"], name: "index_billing_checkouts_on_subscription_id"
    t.index ["workspace_id"], name: "index_billing_checkouts_on_workspace_id"
  end

  create_table "billing_payments", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "subscription_id", null: false
    t.bigint "plan_id", null: false
    t.string "mp_payment_id", null: false
    t.integer "amount_cents", null: false
    t.string "status", null: false
    t.datetime "paid_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mp_payment_id"], name: "index_billing_payments_on_mp_payment_id", unique: true
    t.index ["plan_id"], name: "index_billing_payments_on_plan_id"
    t.index ["subscription_id"], name: "index_billing_payments_on_subscription_id"
    t.index ["workspace_id"], name: "index_billing_payments_on_workspace_id"
  end

  create_table "billing_usage_events", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "kind", null: false
    t.datetime "created_at", null: false
    t.bigint "billed_workspace_id", null: false
    t.index ["billed_workspace_id", "kind", "created_at"], name: "idx_usage_events_billed"
    t.index ["workspace_id", "kind", "created_at"], name: "idx_on_workspace_id_kind_created_at_2d6808f67a"
  end

  create_table "categories", force: :cascade do |t|
    t.bigint "workspace_id"
    t.string "name", null: false
    t.string "kind", null: false
    t.string "cost_type"
    t.string "essentiality"
    t.integer "parent_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "is_system_default", default: false, null: false
    t.index ["parent_id"], name: "index_categories_on_parent_id"
    t.index ["workspace_id", "name"], name: "index_categories_on_workspace_id_and_name"
    t.index ["workspace_id"], name: "index_categories_on_workspace_id"
  end

  create_table "category_rules", force: :cascade do |t|
    t.bigint "workspace_id"
    t.string "name", null: false
    t.integer "priority", default: 0, null: false
    t.boolean "active", default: true, null: false
    t.string "kind"
    t.string "keywords"
    t.integer "counterparty_id"
    t.string "tax_id"
    t.integer "category_id"
    t.string "cost_type"
    t.string "essentiality"
    t.string "scope"
    t.string "recurrence"
    t.string "cost_center"
    t.integer "confidence", default: 70, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "origin", default: "manual", null: false
    t.integer "times_reinforced", default: 0, null: false
    t.index ["counterparty_id"], name: "index_category_rules_on_counterparty_id"
    t.index ["priority"], name: "index_category_rules_on_priority"
    t.index ["tax_id"], name: "index_category_rules_on_tax_id"
    t.index ["workspace_id", "active"], name: "index_category_rules_on_workspace_id_and_active"
    t.index ["workspace_id", "origin"], name: "index_category_rules_on_workspace_id_and_origin"
    t.index ["workspace_id"], name: "index_category_rules_on_workspace_id"
  end

  create_table "consents", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "provider", default: "pluggy", null: false
    t.string "external_id"
    t.string "status", default: "pending", null: false
    t.text "connect_token"
    t.string "redirect_url"
    t.jsonb "scopes", default: [], null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "expires_at"
    t.datetime "revoked_at"
    t.datetime "last_synced_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["provider", "external_id"], name: "index_consents_on_provider_and_external_id", unique: true, where: "(external_id IS NOT NULL)"
    t.index ["workspace_id"], name: "index_consents_on_workspace_id"
  end

  create_table "counterparties", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "name", null: false
    t.string "kind", null: false
    t.string "tax_id"
    t.string "tax_id_status", default: "not_informed", null: false
    t.string "tax_id_source"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "name"], name: "index_counterparties_on_workspace_id_and_name"
    t.index ["workspace_id", "tax_id"], name: "index_counterparties_on_workspace_and_tax_id", unique: true, where: "(tax_id IS NOT NULL)"
    t.index ["workspace_id"], name: "index_counterparties_on_workspace_id"
  end

  create_table "document_extractions", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "document_id", null: false
    t.string "status", default: "pending", null: false
    t.text "raw_text"
    t.jsonb "extracted_data", default: {}, null: false
    t.jsonb "suggested_transaction_data", default: {}, null: false
    t.integer "confidence_score"
    t.string "processor_name"
    t.string "processor_version"
    t.text "error_message"
    t.datetime "started_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["document_id"], name: "index_document_extractions_on_document_id"
    t.index ["status"], name: "index_document_extractions_on_status"
    t.index ["workspace_id", "document_id"], name: "index_document_extractions_on_workspace_id_and_document_id"
    t.index ["workspace_id"], name: "index_document_extractions_on_workspace_id"
  end

  create_table "documents", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.integer "counterparty_id"
    t.string "status", default: "pending", null: false
    t.string "source", default: "web", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["counterparty_id"], name: "index_documents_on_counterparty_id"
    t.index ["workspace_id", "status"], name: "index_documents_on_workspace_id_and_status"
    t.index ["workspace_id"], name: "index_documents_on_workspace_id"
  end

  create_table "financial_transactions", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "kind", null: false
    t.string "description", null: false
    t.integer "amount_cents", null: false
    t.date "transacted_on"
    t.string "origin", default: "manual", null: false
    t.string "status", default: "pending", null: false
    t.integer "document_id"
    t.integer "counterparty_id"
    t.integer "category_id"
    t.string "counterparty_name_snapshot"
    t.string "counterparty_tax_id_snapshot"
    t.string "counterparty_tax_id_status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.date "due_on"
    t.date "settled_on"
    t.string "settlement_status"
    t.text "notes"
    t.string "cost_type"
    t.string "essentiality"
    t.string "scope"
    t.string "recurrence"
    t.string "cost_center"
    t.integer "classification_confidence"
    t.string "classification_source"
    t.jsonb "classification_reasons", default: [], null: false
    t.bigint "source_document_id"
    t.bigint "reported_ibs_cents"
    t.bigint "reported_cbs_cents"
    t.bigint "reported_total_with_taxes_cents"
    t.bigint "paid_cents"
    t.index ["category_id"], name: "index_financial_transactions_on_category_id"
    t.index ["counterparty_id"], name: "index_financial_transactions_on_counterparty_id"
    t.index ["document_id"], name: "index_financial_transactions_on_document_id"
    t.index ["source_document_id"], name: "index_financial_transactions_on_source_document", unique: true, where: "((status)::text <> 'cancelled'::text)"
    t.index ["workspace_id", "settlement_status", "due_on"], name: "index_financial_transactions_on_settlement"
    t.index ["workspace_id", "status"], name: "index_financial_transactions_on_workspace_id_and_status"
    t.index ["workspace_id", "transacted_on"], name: "index_financial_transactions_on_workspace_id_and_transacted_on"
    t.index ["workspace_id"], name: "index_financial_transactions_on_workspace_id"
  end

  create_table "incoming_messages", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "workspace_channel_id", null: false
    t.bigint "document_id"
    t.string "wa_message_id", null: false
    t.string "from_number"
    t.string "push_name"
    t.string "kind", default: "text", null: false
    t.text "text"
    t.string "status", default: "received", null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "received_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "media_url"
    t.string "mime_type"
    t.index ["document_id"], name: "index_incoming_messages_on_document_id"
    t.index ["workspace_channel_id", "wa_message_id"], name: "index_incoming_messages_on_channel_and_wa_id", unique: true
    t.index ["workspace_channel_id"], name: "index_incoming_messages_on_workspace_channel_id"
    t.index ["workspace_id"], name: "index_incoming_messages_on_workspace_id"
  end

  create_table "insights", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "kind", null: false
    t.string "severity", default: "info", null: false
    t.string "title"
    t.text "message"
    t.jsonb "data", default: {}, null: false
    t.string "status", default: "active", null: false
    t.date "generated_on"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "kind", "generated_on"], name: "index_insights_on_workspace_kind_day", unique: true
    t.index ["workspace_id", "status"], name: "index_insights_on_workspace_id_and_status"
    t.index ["workspace_id"], name: "index_insights_on_workspace_id"
  end

  create_table "kpi_snapshots", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "period_label", null: false
    t.date "period_start"
    t.date "period_end"
    t.date "captured_on"
    t.bigint "income_cents", default: 0, null: false
    t.bigint "expense_cents", default: 0, null: false
    t.bigint "balance_cents", default: 0, null: false
    t.integer "health_score"
    t.bigint "burn_rate_cents"
    t.jsonb "data", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "period_label"], name: "index_kpi_snapshots_on_workspace_id_and_period_label", unique: true
    t.index ["workspace_id"], name: "index_kpi_snapshots_on_workspace_id"
  end

  create_table "open_finance_events", force: :cascade do |t|
    t.string "provider", null: false
    t.string "event_id", null: false
    t.string "kind", null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "processed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_open_finance_events_on_created_at"
    t.index ["provider", "event_id"], name: "index_open_finance_events_on_provider_and_event_id", unique: true
  end

  create_table "outgoing_messages", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "workspace_channel_id", null: false
    t.bigint "incoming_message_id"
    t.string "to_number", null: false
    t.text "body", null: false
    t.string "status", default: "pending", null: false
    t.string "provider_message_id"
    t.integer "attempts", default: 0, null: false
    t.text "error"
    t.datetime "sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "message_type", default: "text", null: false
    t.jsonb "payload", default: {}, null: false
    t.jsonb "metadata", default: {}, null: false
    t.index ["status"], name: "index_outgoing_messages_on_status"
    t.index ["workspace_channel_id"], name: "index_outgoing_messages_on_workspace_channel_id"
    t.index ["workspace_id"], name: "index_outgoing_messages_on_workspace_id"
  end

  create_table "plans", force: :cascade do |t|
    t.string "name", null: false
    t.string "slug", null: false
    t.integer "monthly_price_cents", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "setup_fee_cents", default: 0, null: false
    t.integer "max_documents_month"
    t.integer "max_whatsapp_messages_month"
    t.integer "max_users"
    t.boolean "includes_email_channel", default: false, null: false
    t.boolean "includes_kpi_advanced", default: false, null: false
    t.boolean "includes_open_finance", default: false, null: false
    t.string "status", default: "active", null: false
    t.integer "founder_price_cents"
    t.boolean "self_service", default: true, null: false
    t.string "segment"
    t.integer "max_workspaces", default: 1, null: false
    t.index ["slug"], name: "index_plans_on_slug", unique: true
    t.index ["status"], name: "index_plans_on_status"
  end

  create_table "reconciliation_matches", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "bank_transaction_id", null: false
    t.bigint "financial_transaction_id", null: false
    t.integer "score", default: 0, null: false
    t.string "status", default: "suggested", null: false
    t.string "matched_by", default: "system", null: false
    t.jsonb "reasons", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "applied_cents"
    t.index ["bank_transaction_id"], name: "index_reconciliation_matches_on_bank_transaction_id"
    t.index ["financial_transaction_id"], name: "index_reconciliation_matches_on_financial_transaction_id"
    t.index ["workspace_id"], name: "index_reconciliation_matches_on_workspace_id"
  end

  create_table "service_checks", force: :cascade do |t|
    t.string "name", null: false
    t.boolean "ok", default: false, null: false
    t.string "detail"
    t.datetime "checked_at", null: false
    t.index ["name"], name: "index_service_checks_on_name", unique: true
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "subscriptions", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "plan_id", null: false
    t.string "status", default: "trial", null: false
    t.datetime "starts_at"
    t.datetime "ends_at"
    t.datetime "trial_ends_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "price_cents"
    t.string "billing_method"
    t.datetime "founder_until"
    t.string "mp_preapproval_id"
    t.datetime "canceled_at"
    t.bigint "next_plan_id"
    t.datetime "next_plan_at"
    t.index ["mp_preapproval_id"], name: "index_subscriptions_on_mp_preapproval_id", unique: true
    t.index ["next_plan_id"], name: "index_subscriptions_on_next_plan_id"
    t.index ["plan_id"], name: "index_subscriptions_on_plan_id"
    t.index ["workspace_id", "status"], name: "index_subscriptions_on_workspace_id_and_status"
    t.index ["workspace_id"], name: "index_subscriptions_on_workspace_id", unique: true
  end

  create_table "trial_phones", force: :cascade do |t|
    t.string "digest", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.index ["digest"], name: "index_trial_phones_on_digest", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "trial_started_at"
    t.datetime "terms_accepted_at"
    t.string "terms_version"
    t.integer "failed_attempts", default: 0, null: false
    t.datetime "locked_at"
    t.boolean "admin", default: false, null: false
    t.datetime "guide_seen_at"
    t.datetime "first_steps_hidden_at"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
  end

  create_table "workspace_channels", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "channel_type", default: "whatsapp", null: false
    t.string "provider", default: "evolution", null: false
    t.string "instance"
    t.string "phone"
    t.string "external_id"
    t.string "status", default: "pending", null: false
    t.string "webhook_token"
    t.jsonb "settings", default: {}, null: false
    t.datetime "last_event_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "phone_number_id"
    t.string "business_account_id"
    t.string "display_phone_number"
    t.text "access_token"
    t.text "refresh_token"
    t.string "verify_token"
    t.string "webhook_secret"
    t.boolean "active", default: true, null: false
    t.index ["instance"], name: "index_workspace_channels_on_instance", unique: true
    t.index ["phone_number_id"], name: "index_workspace_channels_on_phone_number_id", unique: true
    t.index ["workspace_id", "channel_type"], name: "index_workspace_channels_on_workspace_id_and_channel_type"
    t.index ["workspace_id"], name: "index_workspace_channels_on_workspace_id"
  end

  create_table "workspace_memories", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.string "key", null: false
    t.text "value", null: false
    t.string "source", default: "system", null: false
    t.integer "relevance", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "key"], name: "index_workspace_memories_on_workspace_id_and_key"
    t.index ["workspace_id"], name: "index_workspace_memories_on_workspace_id"
  end

  create_table "workspace_users", force: :cascade do |t|
    t.bigint "workspace_id", null: false
    t.bigint "user_id", null: false
    t.string "role", default: "member", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_workspace_users_on_user_id"
    t.index ["workspace_id", "user_id"], name: "index_workspace_users_on_workspace_id_and_user_id", unique: true
    t.index ["workspace_id"], name: "index_workspace_users_on_workspace_id"
  end

  create_table "workspaces", force: :cascade do |t|
    t.string "name", null: false
    t.string "kind", null: false
    t.string "tax_id"
    t.string "status", default: "active", null: false
    t.bigint "owner_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "whatsapp_number"
    t.string "whatsapp_key"
    t.datetime "whatsapp_verified_at"
    t.string "whatsapp_verification_code"
    t.datetime "whatsapp_verification_sent_at"
    t.index ["owner_id"], name: "index_workspaces_on_owner_id"
    t.index ["whatsapp_key"], name: "index_workspaces_on_verified_whatsapp_key", unique: true, where: "(whatsapp_verified_at IS NOT NULL)"
  end

  add_foreign_key "accountant_accesses", "users"
  add_foreign_key "accountant_accesses", "workspaces"
  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "agent_messages", "workspaces"
  add_foreign_key "billing_checkouts", "plans"
  add_foreign_key "billing_checkouts", "subscriptions"
  add_foreign_key "billing_checkouts", "workspaces"
  add_foreign_key "billing_payments", "plans"
  add_foreign_key "billing_payments", "subscriptions"
  add_foreign_key "billing_payments", "workspaces"
  add_foreign_key "billing_usage_events", "workspaces"
  add_foreign_key "categories", "workspaces"
  add_foreign_key "category_rules", "workspaces"
  add_foreign_key "counterparties", "workspaces"
  add_foreign_key "document_extractions", "documents"
  add_foreign_key "document_extractions", "workspaces"
  add_foreign_key "documents", "workspaces"
  add_foreign_key "financial_transactions", "workspaces"
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "subscriptions", "plans"
  add_foreign_key "subscriptions", "plans", column: "next_plan_id"
  add_foreign_key "subscriptions", "workspaces"
  add_foreign_key "workspace_memories", "workspaces"
  add_foreign_key "workspace_users", "users"
  add_foreign_key "workspace_users", "workspaces"
  add_foreign_key "workspaces", "users", column: "owner_id"
end
