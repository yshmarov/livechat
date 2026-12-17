# frozen_string_literal: true

module Livechat
  # The inbox's queries: one page of the list with its counts, filters and
  # change token, for the JSON API (InboxController), and the answer for a
  # visitor nobody can write to, shared with the agent's new page
  # (ConversationsController).
  module InboxListing
    extend ActiveSupport::Concern

    PER_PAGE = 50

    # One page of the conversation list, with everything the page shows beside
    # it: tab counts, the site filter, unread badges and who has replied.
    Listing = Struct.new(:status, :query, :counts, :offset, :sites, :site,
                         :conversations, :more, :unread, :agents, keyword_init: true)

    private

    def inbox_listing
      status = Conversation::STATUSES.include?(params[:status]) ? params[:status] : 'open'
      query = params[:q].to_s.strip.presence
      offset = params[:offset].to_i.clamp(0, 1_000_000)
      sites = inbox_sites
      site = params[:site].presence_in(sites)

      scope = tenant_conversations.where(status: status).recent_first
      scope = search(scope, query) if query
      scope = scope.from_site(site) if site
      page = scope.offset(offset).limit(PER_PAGE + 1).to_a
      conversations = page.first(PER_PAGE)

      # Unread badges and participating agents for the whole page, one query each.
      ids = conversations.map(&:id)
      unread = Message.from_visitor.unread.where(conversation_id: ids).group(:conversation_id).count
      agents = Message.from_agent.where(conversation_id: ids)
                      .distinct.pluck(:conversation_id, :agent_label)
                      .group_by(&:first).transform_values { |pairs| pairs.map(&:last) }

      Listing.new(status: status, query: query, counts: tenant_conversations.group(:status).count,
                  offset: offset, sites: sites, site: site, conversations: conversations,
                  more: page.size > PER_PAGE, unread: unread, agents: agents)
    end

    # A token that changes whenever anything an agent can see in the list
    # changes — new message, new thread, resolve/reopen. Counted within the
    # tenant, so another tenant's activity never moves it.
    def inbox_token
      conversations = tenant_conversations
      [newest_message_mark(conversations),
       conversations.count,
       conversations.where(status: 'open').count].join('-')
    end

    # Moves with every message. The newest id says so on its own; with uuids the
    # time each message leaves on its conversation does.
    def newest_message_mark(conversations)
      return conversations.maximum(:last_activity_at).to_f unless Message.sequential_ids?

      Message.where(conversation_id: conversations.select(:id)).maximum(:id).to_i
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

    # Why an agent cannot write first to a visitor id that lookup_visitor
    # did not resolve.
    def unknown_visitor_message
      if Livechat.config.find_visitor
        'No visitor with that id.'
      else
        'Set Livechat.config.find_visitor to write to visitors first.'
      end
    end
  end
end
