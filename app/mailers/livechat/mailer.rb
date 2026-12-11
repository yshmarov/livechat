# frozen_string_literal: true

module Livechat
  # The two built-in notification emails. Plain text, no branding — they are
  # nudges back into the conversation, not newsletters. A host that brands its
  # customer email can wrap the visitor's in its own layout with
  # config.mailer_layout. Both require config.mailer_from; the callers in
  # Livechat::Notifications enforce the rest of the conditions (recipients
  # present, first unread message).
  class Mailer < ActionMailer::Base
    MAX_MESSAGES = 5

    # To the team: a visitor wrote and nobody has read it.
    def new_visitor_message(message)
      @message = message
      @conversation = message.conversation
      @inbox_url = inbox_url(@conversation)
      assign_unread_digest(message, @conversation.messages.from_visitor)

      mail from: Livechat.config.mailer_from,
           to: Livechat.config.agent_email_list(@conversation),
           subject: I18n.t('livechat.mail.visitor_subject',
                           name: @conversation.display_name, app: Livechat.app_name,
                           default: '%{name} wrote to you on %{app}')
    end

    # To the visitor: an agent replied while they were away, or wrote first.
    def new_agent_reply(message)
      @message = message
      @conversation = message.conversation
      @chat_url = chat_url(@conversation)
      @first_contact = @conversation.messages.from_visitor.where(id: ...message.id).none?
      assign_unread_digest(message, @conversation.messages.from_agent)

      subject = if @first_contact
                  I18n.t('livechat.mail.first_message_subject', name: message.public_label, app: Livechat.app_name,
                                                                default: '%{name} sent you a message on %{app}')
                else
                  I18n.t('livechat.mail.reply_subject', name: message.public_label, app: Livechat.app_name,
                                                        default: '%{name} replied to you on %{app}')
                end
      layout = Livechat.config.mailer_layout
      mail(from: Livechat.config.mailer_from, to: @conversation.visitor_email, subject: subject,
           **reply_by_email_headers(@conversation)) do |format|
        format.text
        format.html { render layout: layout } if layout
      end
    end

    private

    # With replies by email on, the visitor's email answers to the
    # conversation's own address, and carries a reference every email about
    # this conversation shares, so mail clients thread them together. Off,
    # the email is exactly what it was before.
    def reply_by_email_headers(conversation)
      reply_to = InboundEmail.address_for(conversation)
      @reply_by_email = reply_to.present?
      return {} unless reply_to

      reference = InboundEmail.thread_reference(conversation)
      { reply_to: reply_to, 'In-Reply-To' => reference, 'References' => reference }
    end

    # An absolute link to the inbox needs a host. Reuse the one hosts already
    # configure for Action Mailer (Devise needs it too); without one, the
    # email simply carries no link.
    def inbox_url(conversation)
      host = default_url_options[:host] || ActionMailer::Base.default_url_options[:host]
      return unless host

      Livechat::Engine.routes.url_helpers.conversation_url(
        conversation, host: host, **default_url_options.except(:host),
                      script_name: Livechat.config.mount_path.chomp('/')
      )
    rescue StandardError
      nil
    end

    # Where the visitor continues: the chat page, on the origin they wrote
    # from. That origin is where their guest cookie lives — a marketing site
    # proxying the mount path is a different origin from the app's own host,
    # and a link to the app's host would open an empty chat there. A page of
    # the host's own (chat_path outside the mount) prefers the mailer host,
    # since only the mount path is proxied. Without the chat page, it is the
    # page they last wrote from, as before.
    #
    # A signed-in visitor keeps that last page when the target is the engine's
    # page: theirs is usually behind the host's login, which takes a
    # signed-out reader through sign-in and back to their thread. The engine's
    # page can't ask the host to sign anyone in, and would show them an empty
    # guest chat instead.
    #
    # An email has no request, so a callable chat_path is asked with one
    # rebuilt from the page the visitor last wrote from: its URL, host and the
    # Origin a browser on that page sends. That is all a host needs to tell a
    # visitor who wrote from an embedding site from one who wrote in the app.
    def chat_url(conversation)
      path = Livechat.chat_path(request: visitor_request(conversation))
      return conversation.page_url unless path
      return path if path.match?(%r{\Ahttps?://}i)
      if conversation.visitor_id.present? && conversation.page_url.present? &&
         path == Livechat.config.engine_chat_path
        return conversation.page_url
      end

      origins = [origin_of(conversation.page_url), mailer_origin]
      origins.reverse! unless path.start_with?(Livechat.config.engine_chat_path)
      origin = origins.compact.first
      return unless origin

      url = "#{origin}#{path}"
      locale = conversation.locale.presence
      return url unless locale

      separator = path.include?('?') ? '&' : '?'
      "#{url}#{separator}locale=#{URI.encode_www_form_component(locale)}"
    end

    def visitor_request(conversation)
      origin = origin_of(conversation.page_url)
      env = origin ? Rack::MockRequest.env_for(conversation.page_url, 'HTTP_ORIGIN' => origin) : Rack::MockRequest.env_for('/')
      ActionDispatch::Request.new(env)
    rescue StandardError
      ActionDispatch::Request.new(Rack::MockRequest.env_for('/'))
    end

    def origin_of(url)
      uri = URI.parse(url.to_s)
      return unless uri.host && %w[http https].include?(uri.scheme)

      URI::Generic.build(scheme: uri.scheme, host: uri.host, port: uri.port == uri.default_port ? nil : uri.port).to_s
    rescue URI::InvalidURIError
      nil
    end

    def mailer_origin
      options = ActionMailer::Base.default_url_options.merge(default_url_options)
      return unless options[:host]

      ActionDispatch::Http::URL.full_url_for(options.slice(:host, :protocol, :port).merge(path: '')).chomp('/')
    rescue StandardError
      nil
    end

    def assign_unread_digest(message, side)
      scope = side.unread.where(id: message.id..).chronological
      unread_count = scope.count
      @messages = scope.limit(MAX_MESSAGES).to_a
      @messages = [message] if @messages.empty?
      @message_count = [unread_count, @messages.size].max
      @more_count = [@message_count - @messages.size, 0].max
      @attachment_names = @messages.index_with { |digest_message| attachment_names(digest_message) }
    end

    def attachment_names(message)
      return [] unless message.files_attached?

      message.attached_files.map { |file| file.filename.to_s }
    end
  end
end
