# frozen_string_literal: true

module Livechat
  # The inbox. Every action is gated by config.authorize_agent; any
  # authorized teammate can read and answer any thread — it's a shared line,
  # not an assignment queue.
  class ConversationsController < DashboardController
    before_action :set_conversation, except: %i[index index_poll new create]
    before_action :set_visitor, only: %i[new create]

    include InboxListing

    def index
      listing = inbox_listing
      @status = listing.status
      @query = listing.query
      @counts = listing.counts
      @offset = listing.offset
      @sites = listing.sites
      @site = listing.site
      @more = listing.more
      @conversations = listing.conversations
      @unread = listing.unread
      @agents = listing.agents

      return if params[:conversation_id].blank?

      @selected_conversation = tenant_conversations.find_by(id: params[:conversation_id])
      return unless @selected_conversation

      @messages = @selected_conversation.messages.chronological.with_files.to_a
      @selected_conversation.mark_read_for_agent!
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

    helper_method :inbox_token, :livechat_tenant

    def set_visitor
      @visitor = Livechat.config.lookup_visitor(params[:visitor_id])
      return if @visitor

      render plain: unknown_visitor_message, status: :not_found
    end
  end
end
