# frozen_string_literal: true

# LIVECHAT_TEST_UUIDS=1 runs the suite as a host that keys its models with
# uuids sees it: ids are random strings, so nothing may read an order out of them.
uuids = ENV['LIVECHAT_TEST_UUIDS'].present?
id_option = uuids ? { id: :string } : {}
id_type = uuids ? { type: :string } : {}
if uuids
  ActiveRecord::Base.before_create { self.id ||= SecureRandom.uuid if self.class.columns_hash['id'].type == :string }
  Livechat::ApplicationRecord.implicit_order_column = :created_at # for the tests' own .last
end

ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :livechat_conversations, **id_option, force: true do |t|
    t.string :visitor_token
    t.string :visitor_id
    t.string :visitor_label
    t.string :visitor_email
    t.string :status, null: false, default: 'open'
    t.string :last_message_preview
    t.datetime :last_activity_at
    t.string :page_url
    t.string :locale
    t.string :tenant
    t.timestamps
  end
  add_index :livechat_conversations, :visitor_token
  add_index :livechat_conversations, :visitor_id
  add_index :livechat_conversations, :status
  add_index :livechat_conversations, :last_activity_at
  add_index :livechat_conversations, %i[tenant status]

  create_table :livechat_messages, **id_option, force: true do |t|
    t.references :conversation, null: false, index: false, **id_type,
                                foreign_key: { to_table: :livechat_conversations }
    t.string :author_type, null: false
    t.string :agent_id
    t.string :agent_label
    t.text :body
    t.string :event
    t.datetime :read_at
    t.timestamps
  end
  add_index :livechat_messages, %i[conversation_id id]

  # Active Storage — the host provides these in a real app (rails
  # active_storage:install); defined here so attachment tests have somewhere
  # to write.
  create_table :active_storage_blobs, force: true do |t|
    t.string   :key,          null: false
    t.string   :filename,     null: false
    t.string   :content_type
    t.text     :metadata
    t.string   :service_name, null: false
    t.bigint   :byte_size,    null: false
    t.string   :checksum
    t.datetime :created_at, null: false
  end
  add_index :active_storage_blobs, :key, unique: true

  create_table :active_storage_attachments, force: true do |t|
    t.string     :name,        null: false
    t.references :record,      null: false, polymorphic: true, index: false, **id_type
    t.references :blob,        null: false
    t.datetime   :created_at,  null: false
  end
  add_index :active_storage_attachments,
            %i[record_type record_id name blob_id],
            name: :index_active_storage_attachments_uniqueness, unique: true

  create_table :active_storage_variant_records, force: true do |t|
    t.references :blob, null: false, index: false
    t.string     :variation_digest, null: false
  end
  add_index :active_storage_variant_records,
            %i[blob_id variation_digest],
            name: :index_active_storage_variant_records_uniqueness, unique: true
end
