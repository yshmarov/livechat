# frozen_string_literal: true

module Livechat
  # The inbox as a JSON API: every read and write the inbox makes. The pages
  # (ConversationsController) are shells that dashboard.js fills from here,
  # and a port of the server to another framework implements the same
  # contract. Gated by config.authorize_agent and scoped to the request's
  # tenant. JSON only: a validation error is a 422 with { errors: [...] },
  # never a redirect with a flash.
  #
  # Inherits DashboardController, so a host's base_controller_class and its
  # CSRF setup apply here too. Writes need the X-CSRF-Token header.
  class InboxController < DashboardController
    include InboxListing

    before_action :set_conversation, except: %i[index create token visitor]

    # GET inbox/conversations?status=&q=&site=&offset=
    def index
      listing = inbox_listing

      render json: {
        status: listing.status,
        query: listing.query,
        site: listing.site,
        sites: listing.sites,
        counts: Conversation::STATUSES.index_with { |status| listing.counts.fetch(status, 0) },
        offset: listing.offset,
        per_page: PER_PAGE,
        more: listing.more,
        token: inbox_token,
        cable: cable_payload(Livechat.inbox_stream(livechat_tenant)),
        conversations: listing.conversations.map do |conversation|
          conversation_json(conversation,
                            unread: listing.unread.fetch(conversation.id, 0),
                            agents: listing.agents.fetch(conversation.id, []))
        end
      }
    end

    # GET inbox/token — cheap: changes whenever the list would. Also what the
    # tab title and desktop alerts need: how many visitor messages wait
    # unread, and the newest of them.
    def token
      unread = Message.from_visitor.unread.where(conversation_id: tenant_conversations.select(:id))
      latest = unread.includes(:conversation).chronological.last

      render json: {
        token: inbox_token,
        unread: unread.count,
        latest: latest && { conversation_id: latest.conversation_id, message_id: latest.id,
                            at: latest.created_at.utc.iso8601(6),
                            name: latest.conversation.display_name, preview: latest.preview }
      }
    end

    # GET inbox/conversations/:id — the thread, read by the agent opening it.
    def show
      messages = @conversation.messages.chronological.with_files.to_a
      @conversation.mark_read_for_agent!

      render json: {
        conversation: conversation_json(@conversation),
        typing: @conversation.typing?('visitor'),
        seen_through: @conversation.seen_by_visitor_through,
        cable: cable_payload("livechat:conversation:#{@conversation.id}"),
        messages: messages.map { |message| message.as_inbox_json(@conversation) }
      }
    end

    # GET inbox/conversations/:id/messages?after=<id> — new messages, for
    # polling. Marks the visitor's messages read only when some arrived, since
    # the agent is looking right at them.
    def messages
      messages = @conversation.messages.chronological.with_files
      messages = messages.after_id(params[:after]) if params[:after].present?
      messages = messages.to_a
      @conversation.mark_read_for_agent! if messages.any?(&:visitor?)

      render json: {
        status: @conversation.status,
        typing: @conversation.typing?('visitor'),
        seen_through: @conversation.seen_by_visitor_through,
        messages: messages.map { |message| message.as_inbox_json(@conversation) }
      }
    end

    # POST inbox/conversations/:id/messages — body and/or files[].
    def reply
      message = @conversation.reply_by!(current_visitor, body: params[:body].to_s.strip, files: params[:files])

      render json: { message: message.as_inbox_json(@conversation) }, status: :created
    rescue ActiveRecord::RecordInvalid => e
      render_errors(e.record)
    end

    # POST inbox/conversations — visitor_id, body and/or files[]. The first
    # message to a visitor config.find_visitor knows. Someone who already has
    # a thread gets the message there: one thread per visitor.
    def create
      visitor = Livechat.config.lookup_visitor(params[:visitor_id])
      return render json: { errors: [unknown_visitor_message] }, status: :not_found unless visitor

      message = nil
      ActiveRecord::Base.transaction do
        message = tenant_conversations.for_visitor_or_start!(visitor).post_agent_message!(
          body: params[:body].to_s.strip,
          agent_id: current_agent_id,
          agent_label: current_agent_label,
          files: params[:files]
        )
      end
      Notifications.agent_message(message)

      render json: { conversation: conversation_json(message.conversation),
                     message: message.as_inbox_json }, status: :created
    rescue ActiveRecord::RecordInvalid => e
      render_errors(e.record)
    end

    # GET inbox/visitors/:visitor_id — who an agent is about to write to first,
    # and their existing thread if they have one.
    def visitor
      visitor = Livechat.config.lookup_visitor(params[:visitor_id])
      return render json: { errors: [unknown_visitor_message] }, status: :not_found unless visitor

      existing = tenant_conversations.for_visitor(visitor_id: visitor.id)
      render json: {
        visitor: { id: visitor.id.to_s,
                   label: Livechat.config.visitor_label.call(visitor).presence,
                   email: visitor.try(:email).presence },
        conversation_id: existing&.id,
        emails_enabled: Livechat.config.emails_enabled?
      }
    end

    # POST inbox/conversations/:id/typing
    def typing
      @conversation.typing!('agent')
      head :no_content
    end

    # POST inbox/conversations/:id/resolve — a no-op on a resolved thread.
    def resolve
      @conversation.resolve_by!(current_agent_label)
      render json: { conversation: conversation_json(@conversation.reload) }
    end

    # POST inbox/conversations/:id/reopen — a no-op on an open thread.
    def reopen
      @conversation.reopen_by!(current_agent_label)
      render json: { conversation: conversation_json(@conversation.reload) }
    end

    private

    # A cross-tenant or unknown id is a JSON 404, like any other miss here.
    def set_conversation
      @conversation = tenant_conversations.find_by(id: params[:id])
      render json: { errors: ['Not found'] }, status: :not_found unless @conversation
    end

    # One row of the list, and the head of an open thread. unread and agents
    # are passed in on the list, where they are counted for the whole page.
    def conversation_json(conversation, unread: nil, agents: nil)
      {
        id: conversation.id,
        status: conversation.status,
        name: conversation.display_name,
        email: conversation.visitor_email.presence,
        site: conversation.site_label(request.url),
        locale: conversation.locale.presence,
        preview: conversation.last_message_preview,
        last_activity_at: conversation.last_activity_at&.iso8601,
        unread: unread || conversation.unread_from_visitor_count,
        agents: agents || conversation.messages.from_agent.distinct.pluck(:agent_label)
      }
    end

    # The signed stream for Action Cable nudges, or nil when push is off.
    def cable_payload(stream_name)
      return unless Livechat.action_cable_enabled?

      { url: Livechat.config.action_cable_url, stream: Livechat.sign_stream(stream_name) }
    end

    def render_errors(record)
      render json: { errors: record.errors.full_messages }, status: :unprocessable_entity
    end
  end
end
