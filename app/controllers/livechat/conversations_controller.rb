# frozen_string_literal: true

module Livechat
  # The inbox's pages. Each renders a shell — the host or gem layout, the
  # inbox's assets and a config block — that dashboard.js fills from the inbox
  # JSON API (InboxController), which does every read and write. Every action
  # is gated by config.authorize_agent; any authorized teammate can read and
  # answer any thread — it's a shared line, not an assignment queue.
  #
  # The URLs stay what they always were, so links into the inbox (the email
  # to agents, a host's own notifier) keep working: the list at the mount path
  # (?conversation_id= selects a thread beside it), a thread at /:id, and the
  # first message to a visitor at /new?visitor_id=.
  class ConversationsController < DashboardController
    include InboxListing

    def index; end

    # 404s here, before any JavaScript runs, for an id outside the tenant.
    def show
      @conversation = tenant_conversations.find(params[:id])
    end

    # The first message to a visitor who never wrote. Someone who already has
    # a thread is sent to it instead: one thread per visitor.
    def new
      @visitor = Livechat.config.lookup_visitor(params[:visitor_id])
      return render plain: unknown_visitor_message, status: :not_found unless @visitor

      existing = tenant_conversations.for_visitor(visitor_id: @visitor.id)
      redirect_to conversation_path(existing) if existing
    end
  end
end
