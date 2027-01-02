# frozen_string_literal: true

module Livechat
  # The widget's API. Every action is scoped to the requesting visitor — the
  # signed-in user's id, or the guest cookie token — so there is nothing to
  # enumerate and no id to leak. Gated by config.enabled and rate-limited.
  class VisitorController < ApplicationController
    before_action :require_enabled
    before_action :claim_guest_conversations
    around_action :answer_in_visitor_locale, only: %i[create email]

    if respond_to?(:rate_limit) && Livechat.config.rate_limit
      Livechat::RactorSupport.rate_limit(self, **Livechat.config.rate_limit,
                 only: %i[create email],
                 with: -> { render_rate_limited })
    end
    before_action :discard_honeypot, only: %i[create email]
    before_action :refuse_guest_files, only: :create

    # The name of a field the widget hides from people and screen readers. Only
    # a bot that fills every field it finds sends it with a value.
    HONEYPOT = :website

    # GET widget/conversation(?after=<id>) — the widget's single source of
    # truth: thread status, unread count for the launcher badge, and messages
    # (all of them, or only those after the given id when polling).
    def show
      conversation = find_conversation
      return render json: empty_state unless conversation

      messages = conversation.messages.chronological.with_files
      messages = messages.after_id(params[:after]) if params[:after].present?

      render json: {
        status: conversation.status,
        unread: conversation.messages.from_agent.unread.count,
        email: conversation.visitor_email.present?,
        cable: cable_payload(conversation),
        typing: conversation.typing?('agent'),
        seen_through: (conversation.seen_by_agent_through if Livechat.config.show_seen_to_visitors),
        messages: messages.map(&:as_widget_json)
      }
    end

    # POST widget/messages — first message starts the thread; writing into a
    # resolved thread reopens it.
    def create
      message = nil
      existing = find_conversation
      # Before the cap, which counts, and the thread, which sets the cookie: a
      # mistyped address must leave neither behind.
      return render_email_required if existing.nil? && guest_email_missing?
      return render_rate_limited if existing.nil? && guest_conversation_cap_reached?

      # One transaction, so an invalid first message never leaves an empty
      # conversation behind.
      ActiveRecord::Base.transaction do
        conversation = existing || start_conversation
        message = conversation.post_visitor_message!(params[:body].to_s.strip, files: params[:files])
      end
      refresh_context(message.conversation)
      ensure_visitor_token unless current_visitor_id
      I18n.with_locale(@app_locale) { Notifications.visitor_message(message) }

      render json: { message: message.as_widget_json, first: existing.nil? }, status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: { errors: e.record.errors.full_messages }, status: :unprocessable_entity
    end

    # POST widget/email — a guest leaves an address so replies reach them
    # when they're gone.
    def email
      conversation = find_conversation
      return head :not_found unless conversation

      if conversation.update(visitor_email: params[:email].to_s.strip.presence)
        head :no_content
      else
        render json: { errors: conversation.errors.full_messages }, status: :unprocessable_entity
      end
    end

    # POST widget/read — the visitor opened the panel and saw the replies.
    def read
      find_conversation&.mark_read_for_visitor!
      head :no_content
    end

    # POST widget/typing — a short-lived hint for agents who are watching the
    # inbox. It never starts a thread by itself; only real messages do that.
    def typing
      find_conversation&.typing!('visitor')
      head :no_content
    end

    private

    # An error is read by the visitor. The hook and the team's email are not:
    # create hands those back to the app's own locale.
    def answer_in_visitor_locale(&)
      @app_locale = I18n.locale
      I18n.with_locale(visitor_locale, &)
    end

    # A guest request with the hidden field filled is answered as if it were
    # accepted, so the bot has no reason to retry, and nothing is stored, no
    # cookie set, no hook run and no email sent. Signed-in visitors are never
    # checked: an account is already a better signal than a field.
    def discard_honeypot
      return if current_visitor_id || params[HONEYPOT].blank?

      Rails.logger.info("[livechat] discarded a #{action_name} request that filled the honeypot")
      return head :no_content if action_name == 'email'

      render json: { message: { id: nil, author: 'visitor', label: nil, body: params[:body].to_s.strip,
                                event: nil, attachments: [], at: Time.current.iso8601 } },
             status: :created
    end

    # The widget draws no file buttons for these guests, so this meets a page
    # opened before the setting changed, or a client of someone's own. Refused
    # rather than dropped, so nobody believes a file arrived.
    def refuse_guest_files
      return if params[:files].blank? || !Livechat.attachments_enabled?
      return if Livechat.visitor_attachments_enabled?(signed_in: current_visitor.present?)

      message = I18n.t('livechat.attachment_error', default: 'Some files could not be sent.')
      render json: { errors: [message] }, status: :unprocessable_entity
    end

    def guest_email_missing?
      Livechat.config.guest_email_required && current_visitor_id.nil? &&
        !Conversation.reachable_email?(guest_email)
    end

    # The flag tells a widget that shows no email field, on a page opened before
    # the setting changed, to show one now.
    def render_email_required
      message = I18n.t('livechat.email_required',
                       default: 'Not sent yet. Enter a valid email address so that we can answer you.')
      render json: { errors: [message], email_required: true }, status: :unprocessable_entity
    end

    def guest_email = params[:email].to_s.strip

    # Counts a new guest conversation against today's cap for this address
    # and says whether it is over. The count is taken before the thread is
    # made, so concurrent requests cannot slip past it. The address is the one
    # rate_limit already uses, so a proxy-signed `by:` applies here too.
    def guest_conversation_cap_reached?
      limit = Livechat.config.guest_conversations_per_day
      return false if current_visitor_id || !limit

      by = Livechat.config.rate_limit.try(:[], :by)
      address = by ? instance_exec(&by) : request.remote_ip
      key = "livechat/guest_conversations/#{Date.current.iso8601}/#{Digest::SHA256.hexdigest(address.to_s)}"
      count = Rails.cache.increment(key, 1, expires_in: 1.day)
      count.present? && count > limit.to_i
    end

    def find_conversation
      tenant_conversations.for_visitor(visitor_id: current_visitor_id, visitor_token: visitor_token)
    end

    def start_conversation
      tenant_conversations.create!(
        visitor_id: current_visitor_id,
        visitor_token: current_visitor_id ? visitor_token : ensure_visitor_token,
        visitor_label: visitor_label,
        visitor_email: (current_visitor ? current_visitor.try(:email) : guest_email).presence,
        page_url: clean_page_url(params[:page_url]),
        locale: params[:locale].to_s.first(10).presence
      )
    end

    def visitor_label
      return unless current_visitor

      Livechat.config.visitor_label.call(current_visitor).presence
    end

    # page_url and locale track the visitor's LAST message, not the first —
    # "where are they stuck right now" is what an answering agent needs.
    def refresh_context(conversation)
      updates = {}
      page_url = clean_page_url(params[:page_url])
      updates[:page_url] = page_url if page_url
      updates[:locale] = params[:locale].to_s.first(10) if params[:locale].present?
      conversation.update_columns(updates) if updates.any?
    end

    def empty_state
      { status: nil, unread: 0, email: false, cable: nil, typing: false, seen_through: nil, messages: [] }
    end

    # The signed stream token and cable URL the widget subscribes with, or nil
    # when push is off. The token is scoped to this conversation and only
    # reaches a visitor who already passed the gate to read it.
    def cable_payload(conversation)
      return unless Livechat.action_cable_enabled?

      { url: Livechat.config.action_cable_url,
        stream: Livechat.sign_stream("livechat:conversation:#{conversation.id}") }
    end
  end
end
