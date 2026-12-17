# frozen_string_literal: true

module Livechat
  # The one place that knows how the engine's rows are ordered. Ids count
  # upwards, so they are the order, and the (conversation_id, id) index serves
  # it. A host that keys its models with uuids has random ids instead, and there
  # rows are ordered by the time they were written.
  class ApplicationRecord < ActiveRecord::Base
    self.abstract_class = true

    def self.sequential_ids? = columns_hash['id'].type == :integer

    # `klass.`, not a bare call: relation delegation caches the method name on
    # the class, which a non-main Ractor may not write.
    scope :chronological, -> { klass.sequential_ids? ? order(:id) : order(:created_at, :id) }

    # Rows written before this one, and this one with everything after it.
    scope :before, lambda { |record|
      klass.sequential_ids? ? where(id: ...record.id) : where(created_at: ...record.created_at)
    }
    scope :from_record, lambda { |record|
      klass.sequential_ids? ? where(id: record.id..) : where(created_at: record.created_at..)
    }
  end
end
