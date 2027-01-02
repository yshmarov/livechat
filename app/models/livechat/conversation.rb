# frozen_string_literal: true

require 'digest'

module Livechat
  # One thread per visitor — like a phone line, not a ticket queue. A visitor
  # writing into a resolved conversation reopens it; history stays in place.
  # Visitor identity is loose (no foreign key to the host's user table):
  # signed-in visitors are keyed by visitor_id, guests by a cookie token.
  class Conversation < ApplicationRecord
    STATUSES = %w[open resolved].freeze
    TYPING_TTL = 8.seconds

    has_many :messages, dependent: :destroy

    validates :status, inclusion: { in: STATUSES }
    validates :visitor_email, length: { maximum: 254 },
                              format: { with: URI::MailTo::EMAIL_REGEXP },
                              allow_blank: true
    validate :some_visitor_identity

    scope :recent_first, -> { order(last_activity_at: :desc, id: :desc) }

    # Multi-tenancy: every thread belongs to an opaque tenant key (nil = the
    # single global desk). A string like visitor_id, no foreign key into the
    # host's tables. See Livechat.config.tenant. The class methods below
    # (for_visitor, for_visitor_or_start!, claim!) honor it when called on
    # this scope: they look up and create inside it.
    #
    # A blank key finds nothing, never the threads without a tenant. A key
    # needs the column, and its absence is an error rather than an unscoped query.
    scope :for_tenant, lambda { |tenant|
      if tenant.present?
        unless column_names.include?('tenant')
          raise ArgumentError, 'config.tenant is set, but livechat_conversations has no tenant column. ' \
                               'Run bin/rails generate livechat:tenant && bin/rails db:migrate.'
        end
        where(tenant: tenant.to_s)
      else
        none
      end
    }

    # Threads whose visitor last wrote from a page on this site (as site_of
    # names it). Plain LIKE on page_url over each scheme with and without
    # "www.", so it runs alike on SQLite, PostgreSQL and MySQL; page_url is
    # stored without query or fragment, so a prefix match is the host match.
    scope :from_site, lambda { |site|
      prefixes = %w[https http].product(['', 'www.']).map do |scheme, www|
        sanitize_sql_like("#{scheme}://#{www}#{site.to_s.downcase}")
      end
      sql = prefixes.map { 'LOWER(page_url) = ? OR LOWER(page_url) LIKE ?' }.join(' OR ')
      where(sql, *prefixes.flat_map { |prefix| [prefix, "#{prefix}/%"] })
    }

    # The site a URL belongs to, as the inbox names it: the host without a
    # leading "www.", with the port only when it is not the scheme's default.
    def self.site_of(url)
      uri = URI.parse(url.to_s)
      return if uri.host.blank?

      host = uri.host.downcase.delete_prefix('www.')
      uri.port == uri.default_port ? host : "#{host}:#{uri.port}"
    rescue URI::InvalidURIError
      nil
    end

    # Which site this thread came from, for an app that embeds the widget on
    # sites of its own: the host of the page the visitor last wrote from. nil
    # when that is the inbox's own host (inbox_url), so an app with one surface
    # shows nothing new. The host only, never the path: the full URL was
    # dropped from the inbox as noise.
    def site_label(inbox_url)
      site = self.class.site_of(page_url)
      site unless site.nil? || site == self.class.site_of(inbox_url)
    end

    # Host-controlled retention. Only resolved threads whose last activity is
    # older than the supplied cutoff are removed; open conversations are never
    # deleted automatically. Destroying (rather than delete_all) lets Rails run
    # the message and Active Storage attachment lifecycle. Returns the number
    # of conversations destroyed so a scheduled job can report what it did.
    def self.purge_resolved(older_than:)
      destroyed = 0
      where(status: 'resolved', last_activity_at: ...older_than).find_each do |conversation|
        conversation.destroy!
        destroyed += 1
      end
      destroyed
    end

    # Stricter than the column's own validation, which accepts "ann@gmail": an
    # address asked for so that a reply can reach it needs a domain with a dot.
    def self.reachable_email?(email)
      email.length <= 254 && email.match?(URI::MailTo::EMAIL_REGEXP) && email.split('@').last.include?('.')
    end

    def open? = status == 'open'
    def resolved? = status == 'resolved'

    # The visitor's ongoing thread. Signed-in identity wins; guests are found
    # by their cookie token (only unclaimed threads — a token that has been
    # adopted by a user belongs to that user now).
    def self.for_visitor(visitor_id: nil, visitor_token: nil)
      if visitor_id.present?
        where(visitor_id: visitor_id.to_s).chronological.last
      elsif visitor_token.present?
        for_guest_token(visitor_token).chronological.last
      end
    end

    TOKEN_PREFIX = 'sha256:'

    # Guest tokens are stored as "sha256:<hex>", never raw, so a copy of the
    # database or a backup cannot be replayed as a cookie. Idempotent: a
    # value that already carries the prefix is kept as is.
    def self.digest_token(token)
      token = token.to_s
      return token.presence if token.start_with?(TOKEN_PREFIX)

      token.empty? ? nil : "#{TOKEN_PREFIX}#{Digest::SHA256.hexdigest(token)}"
    end

    # The unclaimed threads of a guest, found by the raw cookie value. Rows
    # written before tokens were digested still hold the raw value until
    # `rake livechat:digest_guest_tokens` runs, so those match too, but a
    # cookie that itself starts with the prefix never matches a raw row: a
    # leaked digest must not work as a cookie.
    def self.for_guest_token(raw)
      raw = raw.to_s
      return none if raw.empty?

      where(visitor_token: token_candidates(raw), visitor_id: nil)
    end

    # Does this stored token belong to the guest holding this cookie value?
    def self.guest_token_matches?(stored, raw)
      stored = stored.to_s
      raw = raw.to_s
      return false if stored.empty? || raw.empty?

      token_candidates(raw).any? { |candidate| ActiveSupport::SecurityUtils.secure_compare(stored, candidate) }
    end

    def self.token_candidates(raw)
      # Always hashed, even when it already looks like a digest: the cookie
      # is a secret to hash, so a stored digest presented as one matches
      # nothing (digest_token, the writer's, would keep it as is).
      candidates = ["#{TOKEN_PREFIX}#{Digest::SHA256.hexdigest(raw)}"]
      candidates << raw unless raw.start_with?(TOKEN_PREFIX)
      candidates
    end

    def visitor_token=(value)
      super(self.class.digest_token(value))
    end

    # Converts rows that still hold a raw token, in batches. Safe to run
    # again and while the app is serving traffic. Returns the rows converted.
    def self.digest_legacy_tokens!(batch_size: 1000)
      converted = 0
      legacy = unscoped.where.not(visitor_token: [nil, '']).where.not('visitor_token LIKE ?', "#{TOKEN_PREFIX}%")
      legacy.find_each(batch_size: batch_size) do |row|
        raw = row.read_attribute(:visitor_token)
        converted += unscoped.where(id: row.id, visitor_token: raw).update_all(visitor_token: digest_token(raw))
      end
      converted
    end

    # The thread an agent writes into for a visitor found by
    # config.find_visitor: theirs if they have one, else a new one keyed the
    # way current_user keys it, so the widget finds it on their next visit.
    def self.for_visitor_or_start!(visitor)
      for_visitor(visitor_id: visitor.id) ||
        create!(visitor_id: visitor.id.to_s,
                visitor_label: Livechat.config.visitor_label.call(visitor).presence,
                visitor_email: visitor.try(:email).presence)
    end

    # A guest who signs in keeps their conversation: threads started under
    # the cookie token are adopted by the user, once, permanently. A user who
    # already has a thread gets the guest's messages folded into it, so the
    # account never ends up with two threads where the newer hides the older.
    def self.claim!(visitor_token:, visitor_id:, visitor_label: nil)
      return if visitor_token.blank? || visitor_id.blank?

      guests = for_guest_token(visitor_token)
      return unless guests.exists?

      transaction do
        account = where(visitor_id: visitor_id.to_s).chronological.lock.last
        if account
          guests.chronological.each { |guest| guest.merge_into!(account) }
        else
          guests.update_all(visitor_id: visitor_id.to_s, visitor_label: visitor_label)
        end
      end
    end

    def post_visitor_message!(body, files: nil)
      transaction do
        update!(status: 'open') if resolved?
        message = messages.new(author_type: 'visitor', body: body)
        attach(message, files)
        message.save!
        clear_typing!('visitor')
        message
      end
    end

    def post_agent_message!(body:, agent_id:, agent_label:, files: nil)
      message = messages.new(author_type: 'agent', body: body,
                             agent_id: agent_id.to_s, agent_label: agent_label)
      attach(message, files)
      message.save!
      clear_typing!('agent')
      message
    end

    # A reply as the inbox sends one: from `agent` (whatever
    # config.current_user returns, or nil), emailed to the visitor, and marking
    # what they wrote before it read. For replies from outside the inbox, such
    # as an admin panel, a console or a job.
    def reply_by!(agent, body:, files: nil)
      message = post_agent_message!(body: body, files: files,
                                    agent_id: agent.respond_to?(:id) ? agent.id : '0',
                                    agent_label: Livechat.agent_label_for(agent))
      mark_read_for_agent!
      Notifications.agent_message(message)
      message
    end

    def resolve_by!(agent_label)
      return if resolved?

      transaction do
        update!(status: 'resolved')
        messages.create!(author_type: 'system', event: 'resolved', agent_label: agent_label)
      end
    end

    def reopen_by!(agent_label)
      return if open?

      transaction do
        update!(status: 'open')
        messages.create!(author_type: 'system', event: 'reopened', agent_label: agent_label)
      end
    end

    # Denormalized inbox-list fields, refreshed on every message. Written
    # with update_columns: cheap, no callbacks, no updated_at churn.
    def register_message(message)
      updates = { last_activity_at: message.created_at }
      updates[:last_message_preview] = message.preview unless message.system?
      update_columns(updates)
    end

    # Moves every message (they keep their order) and deletes this row rather
    # than destroying it: destroy would cascade to the messages just moved.
    def merge_into!(target)
      messages.update_all(conversation_id: target.id)
      self.class.where(id: id).delete_all

      latest = target.messages.where.not(author_type: 'system').chronological.last
      updates = { last_activity_at: [target.last_activity_at, last_activity_at].compact.max }
      updates[:last_message_preview] = latest.preview if latest
      updates[:status] = 'open' if open?
      %i[visitor_email page_url locale].each do |attribute|
        updates[attribute] = self[attribute] if target[attribute].blank? && self[attribute].present?
      end
      target.update_columns(updates)
    end

    def unread_from_visitor_count = messages.from_visitor.unread.count

    def mark_read_for_agent!
      mark_read(messages.from_visitor)
    end

    def mark_read_for_visitor!
      mark_read(messages.from_agent)
    end

    # The newest visitor message an agent has read, and the newest agent
    # message the visitor has read: where each side's "Seen" mark goes.
    def seen_by_agent_through = newest_read_id(messages.from_visitor)
    def seen_by_visitor_through = newest_read_id(messages.from_agent)

    def display_name
      visitor_label.presence || visitor_email.presence || "Visitor ##{id}"
    end

    def typing!(author_type)
      Rails.cache.write(typing_cache_key(author_type), true, expires_in: TYPING_TTL)
    end

    def typing?(author_type)
      Rails.cache.exist?(typing_cache_key(author_type))
    end

    def clear_typing!(author_type)
      Rails.cache.delete(typing_cache_key(author_type))
    end

    private

    def newest_read_id(side) = side.where.not(read_at: nil).chronological.reverse_order.pick(:id)

    # Returns how many messages it marked, as update_all did. A read that
    # changed something nudges the conversation's stream, so the other side's
    # "Seen" mark appears without waiting for its next poll.
    def mark_read(scope)
      count = scope.unread.update_all(read_at: Time.current)
      broadcast_read if count.positive?
      count
    end

    def broadcast_read
      return unless Livechat.action_cable_enabled?

      RactorSupport.broadcast("livechat:conversation:#{id}", { read: true })
    rescue StandardError => e
      Rails.logger.error("[livechat] cable broadcast failed: #{e.class}: #{e.message}")
    end

    # Attach only real uploads, and only where attachments are enabled — a
    # host without Active Storage (or with attachments off) drops the files
    # silently and the text message still goes through.
    def attach(message, files)
      return unless Livechat.attachments_enabled?

      uploads = Array(files).select { |file| file.respond_to?(:read) }
      uploads = uploads.map { |file| attachment_upload(file) } if Livechat.config.storage_service
      message.files.attach(uploads) if uploads.any?
    end

    def attachment_upload(file)
      {
        io: file,
        filename: upload_filename(file),
        content_type: (file.content_type if file.respond_to?(:content_type)),
        service_name: Livechat.config.storage_service
      }.compact
    end

    def upload_filename(file)
      return file.original_filename if file.respond_to?(:original_filename)
      return File.basename(file.path) if file.respond_to?(:path) && file.path

      'attachment'
    end

    # Every conversation belongs to someone — a signed-in user or at least a
    # guest cookie. An unattributable thread could never be shown to its
    # visitor again.
    def some_visitor_identity
      return if visitor_id.present? || visitor_token.present?

      errors.add(:base, 'needs a visitor_id or a visitor_token')
    end

    def typing_cache_key(author_type)
      "livechat/conversations/#{id}/typing/#{author_type}"
    end
  end
end
