# frozen_string_literal: true

module Livechat
  # One chat entry. Three kinds of author: the visitor, a named agent, or the
  # system (resolve/reopen events, so a thread worked by several teammates
  # stays legible). Agent attribution is stored as loose fields — agent_id
  # plus a label resolved at write time — no foreign key to the host's users.
  class Message < ApplicationRecord
    AUTHOR_TYPES = %w[visitor agent system].freeze
    EVENTS = %w[resolved reopened].freeze
    MAX_BODY_LENGTH = 5_000

    # Attachments ride on Active Storage, which the host installs (it's a
    # standard Rails feature, not a livechat table). Where it isn't present
    # the association simply isn't declared and everything stays text-only.
    ATTACHMENTS_SUPPORTED = defined?(ActiveStorage) ? true : false
    def self.attachments_supported? = ATTACHMENTS_SUPPORTED

    belongs_to :conversation
    has_many_attached :files if ATTACHMENTS_SUPPORTED

    validates :author_type, inclusion: { in: AUTHOR_TYPES }
    validates :body, length: { maximum: MAX_BODY_LENGTH }, allow_blank: true
    validates :body, presence: true, unless: :body_optional?
    validates :agent_id, presence: true, if: :agent?
    validates :event, presence: true, inclusion: { in: EVENTS }, if: :system?
    validates :event, absence: true, unless: :system?
    validate :attachments_within_limits, if: :files_attached?

    # Preloads attachments for a list of messages, so serializing it does not
    # query once per message. A no-op where attachments are off.
    scope :with_files, -> { Livechat.attachments_enabled? ? with_attached_files : all }
    # What a poll has not shown yet. With uuids this goes by creation time, which
    # comes from the clock of whichever server took the message, and those
    # disagree a little. So it looks back OVERLAP seconds before the message
    # named, or one could be skipped for good: expect repeats, and drop the ids
    # already shown. An id it does not know returns everything.
    OVERLAP = 5
    scope :after_id, lambda { |id|
      next where(id: (id.to_i + 1)..) if klass.sequential_ids?

      shown_at = except(:includes, :order).where(id: id).pick(:created_at)
      shown_at ? where(created_at: (shown_at - OVERLAP)..).where.not(id: id) : all
    }
    scope :from_visitor, -> { where(author_type: 'visitor') }
    scope :from_agent, -> { where(author_type: 'agent') }
    scope :unread, -> { where(read_at: nil) }

    after_create_commit :on_created

    def visitor? = author_type == 'visitor'
    def agent? = author_type == 'agent'
    def system? = author_type == 'system'

    def read? = read_at.present?

    # What the widget shows as the sender of an agent message — run through
    # config.agent_display_name, so hosts control how much of the team's
    # identity visitors see.
    def public_label
      agent? ? Livechat.display_name_for(agent_label) : nil
    end

    # The attached files, or an empty list where Active Storage is absent or
    # attachments are off — callers never have to branch on support.
    def attached_files
      files_attached? ? files : []
    end

    def files_attached?
      Livechat.attachments_enabled? && files.attached?
    end

    # A one-line summary for the inbox list: the body, or a note of what was
    # attached when a message is files-only.
    def preview
      return body.to_s.truncate(140) if body.present?
      return '' unless files_attached?

      names = files.map { |file| file.filename.to_s }
      names.one? ? "📎 #{names.first}" : "📎 #{names.size} files"
    end

    def as_widget_json
      {
        id: id,
        author: author_type,
        label: public_label,
        body: system? ? nil : body,
        event: event,
        attachments: attachments_json,
        at: created_at.iso8601
      }
    end

    # The shape the inbox renders — mirrors the thread partial. system events
    # carry a ready localized line; visitor and agent messages carry a display
    # name for the author header. Lives here (not in the controller) so an
    # Action Cable broadcast can build it without a request.
    def as_inbox_json(conversation = self.conversation)
      if system?
        { id: id, author: 'system', event: event, agent: agent_label,
          text: I18n.t("livechat.events.#{event}", agent: agent_label,
                                                   default: "%{agent} #{event} the conversation"),
          at: created_at.to_fs(:short), created_at: created_at.iso8601 }
      else
        { id: id, author: author_type,
          name: agent? ? agent_label : conversation.display_name,
          body: body, attachments: attachments_json, at: created_at.to_fs(:short),
          created_at: created_at.iso8601 }
      end
    end

    # [{ id:, name:, url:, image:, audio:, size: }] — url is the gated engine
    # route; image/audio flags tell clients which native preview to render.
    def attachments_json
      return [] unless files_attached?

      base = Livechat.config.mount_path.to_s.chomp('/')
      files.map do |file|
        content_type = file.content_type.to_s
        { id: file.id,
          name: file.filename.to_s,
          url: "#{base}/attachments/#{file.id}",
          image: AttachmentPolicy.image?(content_type),
          audio: AttachmentPolicy.audio?(content_type),
          size: file.byte_size }
      end
    end

    private

    # A visitor/agent message needs a body unless it carries a file instead —
    # an image with no caption is a perfectly good message. System messages
    # never have a body.
    def body_optional?
      system? || files_attached?
    end

    def attachments_within_limits
      config = Livechat.config
      if files.size > config.max_attachments
        errors.add(:base, I18n.t('livechat.attachments.too_many', count: config.max_attachments,
                                                                  default: 'Too many files (max %{count}).'))
      end

      files.each do |file|
        if file.byte_size > config.max_attachment_size
          errors.add(:base, I18n.t('livechat.attachments.too_large', name: file.filename,
                                                                     default: '%{name} is too large.'))
        end
        types = config.allowed_attachment_types
        next if types.blank? || types.include?(file.content_type)

        errors.add(:base, I18n.t('livechat.attachments.type_rejected', name: file.filename,
                                                                       default: "%{name}'s type isn't allowed."))
      end
    end

    def on_created
      conversation.register_message(self)
      broadcast_new_message
    end

    # Nudge — not the payload — so the client refetches through its normal,
    # authorized path and the rendering/dedup/read logic stays in one place.
    # Rescued: a chat must never break because a cable backend hiccuped.
    def broadcast_new_message
      return unless Livechat.action_cable_enabled?

      RactorSupport.broadcast("livechat:conversation:#{conversation_id}", { nudge: id })
      RactorSupport.broadcast(Livechat.inbox_stream(conversation.try(:tenant)), { nudge: id })
    rescue StandardError => e
      Rails.logger.error("[livechat] cable broadcast failed: #{e.class}: #{e.message}")
    end
  end
end
