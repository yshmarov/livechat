# frozen_string_literal: true

require 'openssl'

module Livechat
  # Replies by email: the visitor answers the "X replied to you" email and
  # what they wrote lands in their conversation.
  #
  # Each conversation gets an address of its own on config.inbound_email_domain:
  #
  #   livechat+<conversation id>-<signature>@in.example.com
  #
  # The signature is an HMAC of the id under a key derived from the app's
  # secret_key_base, so the address needs no column and no migration, and
  # nobody can write into a thread by guessing ids. It is only half of the
  # check: the address travels in an email the visitor can forward, so the
  # sender has to be the conversation's own visitor_email as well, and an
  # Authentication-Results header reporting a DMARC failure rejects the mail.
  #
  # Nothing here depends on Action Mailbox. Livechat::ReplyMailbox calls
  # `receive` with each email routed to it; an app whose own mailbox takes all
  # mail can call it too.
  module InboundEmail
    LOCAL_PREFIX = 'livechat'
    SIGNATURE_LENGTH = 20 # hex characters: 80 bits

    # Parts that sign or encrypt the email rather than carry a file.
    SIGNATURE_TYPES = %w[
      application/pkcs7-signature application/x-pkcs7-signature
      application/pgp-signature application/pgp-encrypted application/pgp-keys
    ].freeze

    AUTOMATED_PRECEDENCE = %w[bulk list junk auto_reply].freeze
    AUTOMATED_HEADERS = %w[List-Id List-Unsubscribe X-Autoreply X-Autorespond X-Autoresponder].freeze
    SYSTEM_SENDER = /\A(?:mailer-daemon|postmaster)@/i

    module_function

    def enabled?
      domain.present?
    end

    def domain
      Livechat.config.inbound_email_domain.to_s.strip.downcase.presence
    end

    # The Reply-To address for a conversation, or nil when replies by email
    # are off.
    def address_for(conversation)
      return unless enabled? && conversation&.id

      id = conversation.id.to_s.downcase
      "#{LOCAL_PREFIX}+#{id}-#{signature(id)}@#{domain}"
    end

    # A stable Message-ID-shaped reference for a conversation, so mail clients
    # thread every email about it together.
    def thread_reference(conversation)
      return unless enabled?

      "<#{LOCAL_PREFIX}-conversation-#{conversation.id}@#{domain}>"
    end

    # Matches any address shaped like a reply address on the configured
    # domain, without checking its signature. For routing, and for an MTA's
    # recipient check (Postfix: `/^livechat\+[0-9a-z-]+@in\.example\.com$/`).
    def address_pattern
      return unless enabled?

      /\A#{LOCAL_PREFIX}\+[0-9a-z-]+-[0-9a-f]{#{SIGNATURE_LENGTH}}@#{Regexp.escape(domain)}\z/i
    end

    # For ApplicationMailbox: `routing Livechat::InboundEmail.route => "livechat/reply"`.
    # Read at match time, so a config change needs no restart of the routing.
    def route
      ->(inbound_email) { reply?(inbound_email.mail) }
    end

    # Is this email addressed to a reply address?
    def reply?(mail)
      pattern = address_pattern
      pattern ? recipients(mail).any? { |address| pattern.match?(address) } : false
    end

    # The conversation a reply address belongs to, or nil for an address that
    # is not one, carries a wrong signature, or names a thread that is gone.
    def conversation_for_address(address)
      return unless enabled?

      local, host = address.to_s.strip.delete_prefix('<').delete_suffix('>').downcase.split('@', 2)
      return unless host == domain && local&.start_with?("#{LOCAL_PREFIX}+")

      id, _, given = local.delete_prefix("#{LOCAL_PREFIX}+").rpartition('-')
      return if id.empty? || given.length != SIGNATURE_LENGTH
      return unless ActiveSupport::SecurityUtils.secure_compare(signature(id), given)

      Conversation.find_by(id: id)
    end

    def conversation_for(mail)
      recipients(mail).each do |address|
        conversation = conversation_for_address(address)
        return conversation if conversation
      end
      nil
    end

    # Posts the reply into its conversation as the visitor and runs the usual
    # notifications. Returns the message, or nil when the email was dropped;
    # why is logged. Never raises for a bad email, so a mailbox can bounce on nil.
    def receive(mail)
      conversation = conversation_for(mail)
      return drop(mail, 'no conversation has this address') unless conversation

      reason = rejection(mail, conversation)
      return drop(mail, reason) if reason

      body = EmailReply.text(mail, addresses: quoted_addresses(conversation))
      body = body.truncate(Message::MAX_BODY_LENGTH)
      files = attachments(mail)
      return drop(mail, 'nothing to post') if body.blank? && files.empty?

      message = post(conversation, body, files)
      return drop(mail, 'the message was invalid') unless message

      Notifications.visitor_message(message)
      message
    end

    # Why an email addressed to `conversation` must not be posted, or nil.
    def rejection(mail, conversation)
      return 'automated email' if automated?(mail)
      return 'sender is not the visitor' unless from_visitor?(mail, conversation)

      'DMARC failed' if dmarc_failed?(mail)
    end

    # Auto-replies, mailing lists, bounces and delivery reports: answering
    # those in the chat would be noise, and could start a loop with an
    # out-of-office reply.
    def automated?(mail)
      auto_submitted = header_values(mail, 'Auto-Submitted').first.to_s.strip.downcase
      return true if auto_submitted.present? && auto_submitted != 'no'
      return true if AUTOMATED_PRECEDENCE.include?(header_values(mail, 'Precedence').first.to_s.strip.downcase)
      return true if AUTOMATED_HEADERS.any? { |name| header_values(mail, name).any? }
      return true if mail.mime_type == 'multipart/report'
      # A null sender: what bounces and delivery reports are sent from. The
      # Mail gem parses "<>" to an empty value.
      return true if header_values(mail, 'Return-Path').any? { |value| ['', '<>'].include?(value.delete(' ')) }

      Array(mail.from).any? { |address| address.to_s.match?(SYSTEM_SENDER) }
    end

    def from_visitor?(mail, conversation)
      email = conversation.visitor_email.to_s.strip.downcase
      return false if email.empty?

      Array(mail.from).map { |address| address.to_s.downcase } == [email]
    end

    # A DMARC verdict of fail in any Authentication-Results header. A sender
    # can add a header of its own, but one that says "fail" can only get its
    # own email rejected, so any header is believed on that. "pass" is not
    # required: plenty of ingresses add no such header.
    def dmarc_failed?(mail)
      header_values(mail, 'Authentication-Results').any? { |value| value.match?(/\bdmarc\s*=\s*fail\b/i) }
    end

    # The email's files, as attachables, keeping within the configured limits
    # rather than failing the whole reply over one of them.
    def attachments(mail)
      return [] unless Livechat.attachments_enabled?

      config = Livechat.config
      files = mail.attachments.filter_map do |part|
        next if SIGNATURE_TYPES.include?(part.mime_type)

        data = part.decoded
        next if data.bytesize > config.max_attachment_size
        next if config.allowed_attachment_types.present? && !config.allowed_attachment_types.include?(part.mime_type)

        { io: StringIO.new(data), filename: part.filename.presence || 'attachment', content_type: part.mime_type }
      end
      files.first(config.max_attachments)
    end

    def post(conversation, body, files)
      conversation.mark_read_for_visitor!
      conversation.post_visitor_message!(body, files: files)
    rescue ActiveRecord::RecordInvalid
      # A file Active Storage identified as a type the app refuses: keep the
      # words rather than lose the reply.
      return if files.empty? || body.blank?

      conversation.post_visitor_message!(body)
    end

    # Where the attribution line of a quoted reply points: our From address
    # and the conversation's own reply address.
    def quoted_addresses(conversation)
      from = begin
        Mail::Address.new(Livechat.config.mailer_from.to_s).address
      rescue StandardError
        nil
      end
      [from, address_for(conversation)].compact
    end

    # Every address the email was delivered to, the envelope's included:
    # X-Original-To is where Postfix records it, so a reply that reached us
    # as a Bcc still finds its conversation. The same list Action Mailbox's
    # own routing matches against.
    def recipients(mail)
      listed = Array(mail.to) + Array(mail.cc) + Array(mail.bcc)
      envelope = %w[X-Original-To X-Forwarded-To].flat_map { |name| header_values(mail, name) }
      (listed + envelope).map { |address| address.to_s.strip }.compact_blank.uniq
    rescue StandardError
      []
    end

    def header_values(mail, name)
      mail.header.fields.select { |field| field.name.to_s.casecmp?(name) }.map { |field| field.value.to_s }
    end

    def signature(id)
      OpenSSL::HMAC.hexdigest('SHA256', key, id.to_s.downcase)[0, SIGNATURE_LENGTH]
    end

    def key
      Rails.application.key_generator.generate_key('livechat/reply-address', 32)
    end

    def drop(mail, reason)
      Rails.logger.info("[livechat] email reply dropped (#{reason}): #{mail.message_id}")
      nil
    end
  end
end
