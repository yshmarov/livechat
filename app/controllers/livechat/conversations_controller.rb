# frozen_string_literal: true

module Livechat
  # The inbox. Every action is gated by config.authorize_agent; any
  # authorized teammate can read and answer any thread — it's a shared line,
  # not an assignment queue.
  class ConversationsController < DashboardController
    before_action :set_conversation, except: %i[index index_poll new create]
    before_action :set_visitor, only: %i[new create]

    PER_PAGE = 50

    def index
      @status = Conversation::STATUSES.include?(params[:status]) ? params[:status] : 'open'
      @query = params[:q].to_s.strip.presence
      @counts = tenant_conversations.group(:status).count
      @offset = params[:offset].to_i.clamp(0, 1_000_000)
      @sites = inbox_sites
      @site = params[:site].presence_in(@sites)

      scope = tenant_conversations.where(status: @status).recent_first
      scope = search(scope, @query) if @query
      scope = scope.from_site(@site) if @site
      page = scope.offset(@offset).limit(PER_PAGE + 1).to_a
      @more = page.size > PER_PAGE
      @conversations = page.first(PER_PAGE)

      if params[:conversation_id].present?
        @selected_conversation = tenant_conversations.find_by(id: params[:conversation_id])
        if @selected_conversation
          @messages = @selected_conversation.messages.chronological.with_files.to_a
          @selected_conversation.mark_read_for_agent!
        end
      end

      # Unread badges and participating agents for the whole page, one query each.
      ids = @conversations.map(&:id)
      @unread = Message.from_visitor.unread.where(conversation_id: ids)
                       .group(:conversation_id).count
      @agents = Message.from_agent.where(conversation_id: ids)
                       .distinct.pluck(:conversation_id, :agent_label)
                       .group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
    end

    # Polled by dashboard.js on the list page: a token that changes whenever
    # anything an agent can see there changes — new message, new thread,
    # resolve/reopen. Counted within the tenant, so another tenant's activity
    # never moves it.
    def index_poll
      render json: { token: inbox_token }
    end

    def show
      @messages = @conversation.messages.chronological.with_files.to_a
      @conversation.mark_read_for_agent!
    end

    # Polled by dashboard.js on the open thread: returns messages newer than
    # ?after=<id> so they can be appended live — no reload, so an agent's
    # half-written reply is never lost. Marks the visitor's messages read,
    # since the agent is looking right at them.
    def poll
      messages = @conversation.messages.chronological.with_files
      messages = messages.after_id(params[:after]) if params[:after].present?
      messages = messages.to_a
      @conversation.mark_read_for_agent! if messages.any?(&:visitor?)

      render json: {
        status: @conversation.status,
        typing: @conversation.typing?('visitor'),
        messages: messages.map { |message| message.as_inbox_json(@conversation) }
      }
    end

    # The first message to a visitor who never wrote. Someone who already has
    # a thread is sent to it instead: one thread per visitor.
    def new
      existing = tenant_conversations.for_visitor(visitor_id: @visitor.id)
      redirect_to conversation_path(existing) if existing
    end

    def create
      message = nil
      ActiveRecord::Base.transaction do
        message = tenant_conversations.for_visitor_or_start!(@visitor).post_agent_message!(
          body: params[:body].to_s.strip,
          agent_id: current_agent_id,
          agent_label: current_agent_label,
          files: params[:files]
        )
      end
      Notifications.agent_message(message)

      redirect_to conversation_path(message.conversation, anchor: "message-#{message.id}")
    rescue ActiveRecord::RecordInvalid => e
      redirect_to new_conversation_path(visitor_id: @visitor.id), alert: e.record.errors.full_messages.first
    end

    def typing
      @conversation.typing!('agent')
      head :no_content
    end

    def resolve
      @conversation.resolve_by!(current_agent_label)
      redirect_back fallback_location: conversation_path(@conversation)
    end

    def reopen
      @conversation.reopen_by!(current_agent_label)
      redirect_back fallback_location: conversation_path(@conversation)
    end

    private

    def set_conversation
      @conversation = tenant_conversations.find(params[:id])
    end

    # Shared by the list page and index_poll, so the first poll matches.
    def inbox_token
      conversations = tenant_conversations
      [Message.where(conversation_id: conversations.select(:id)).maximum(:id).to_i,
       conversations.count,
       conversations.where(status: 'open').count].join('-')
    end
    helper_method :inbox_token, :livechat_tenant

    def set_visitor
      @visitor = Livechat.config.lookup_visitor(params[:visitor_id])
      return if @visitor

      message = if Livechat.config.find_visitor
                  'No visitor with that id.'
                else
                  'Set Livechat.config.find_visitor to write to visitors first.'
                end
      render plain: message, status: :not_found
    end

    # The sites an agent can narrow the list to: this inbox's own host and
    # every site allowed to embed the widget. Read from the allowlist rather
    # than from page_url, which would take a scan of every conversation on
    # each load. Empty, and the filter hidden, until there are two to pick
    # from, so an app with no embedded sites shows nothing new.
    def inbox_sites
      embedded = Array(Livechat.resolve(Livechat.config.allowed_embed_origins, request))
      sites = [request.url, *embedded].filter_map { |url| Conversation.site_of(url) }.uniq
      sites.size > 1 ? sites : []
    end

    # Case-insensitive match on who the visitor is or anything anyone wrote.
    # LOWER(...) LIKE is deliberately plain SQL — portable across SQLite,
    # PostgreSQL and MySQL alike (feedback_engine's proven approach).
    def search(scope, query)
      q = "%#{ActiveRecord::Base.sanitize_sql_like(query.downcase)}%"
      scope.where(
        'LOWER(visitor_label) LIKE :q OR LOWER(visitor_email) LIKE :q OR id IN ' \
        "(SELECT conversation_id FROM #{Message.table_name} WHERE LOWER(body) LIKE :q)",
        q: q
      )
    end
  end
end
