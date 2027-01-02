# frozen_string_literal: true

module Livechat
  # Host-tunable settings. Everything has a safe default, so a fresh install
  # works with zero configuration; the hooks below let an app decide who can
  # chat, who answers, and how everyone is named.
  class Configuration
    # The gem's own agent layout. Compared against, so DashboardController can
    # tell "the host left this alone" from "the host chose this".
    DEFAULT_AGENT_LAYOUT = 'livechat/application'

    # Shown in the widget header and in notification emails. nil resolves to
    # the Rails application name.
    attr_accessor :app_name

    # Per-request gate for the widget and its endpoints. Return false to hide
    # the widget and reject writes for this request.
    attr_accessor :enabled

    # Per-request gate for the inbox. Defaults to development only — override
    # it before deploying, e.g. with an admin check. Independent of `enabled`,
    # so your team can answer from production even where the widget is off.
    attr_accessor :authorize_agent

    # Layout used by the built-in inbox. Override this to render Livechat
    # inside your app's admin shell, e.g. "admin/application".
    attr_accessor :agent_layout

    # The controller the INBOX inherits from, as a String so it resolves lazily
    # rather than at config time. Default: a plain 'ActionController::Base',
    # where `authorize_agent` is the only gate.
    #
    # Name the controller your own admin already inherits from and the inbox
    # adopts that whole stack — layout, helpers, authentication, and any request
    # context your before_actions set up. `agent_layout` covers only the layout,
    # which leaves a host layout calling its own helpers to raise NameError under
    # the engine's isolated namespace.
    #
    # Only the inbox uses it. The widget's endpoints stay on the engine's own
    # public controller, so an admin base controller here can never demand a
    # staff session from a visitor starting a chat.
    attr_accessor :base_controller_class

    # Resolve the current user (optional). Return an object responding to
    # #id, or nil. Receives the request. Signed-in users keep one conversation
    # across devices; guests are tracked with a cookie.
    attr_accessor :current_user

    # Resolve the current tenant (optional, for multi-tenant apps). Return an
    # opaque key — a GlobalID, an id, a subdomain, a slug — or nil. Receives
    # the request, like current_user. nil (the default) is one shared desk:
    # today's behavior. With a resolver, a request it returns nothing for is
    # turned away; return a constant such as "global" for a shared desk.
    # A conversation is stamped with the tenant it starts
    # in; visitors find their thread, and agents see the inbox, only within
    # the request's tenant. The recommended key is a GlobalID
    # (`record.to_gid.to_s`), which matches the `has_livechat` concern.
    attr_accessor :tenant

    # Look up a visitor by the id current_user's object returns, so an agent
    # can write to someone who never wrote first. Receives the id as a String;
    # return the same kind of object current_user does, or nil. nil (the
    # default) turns the feature off. Return nil for anyone your team must not
    # contact — a banned or deleted account, say.
    attr_accessor :find_visitor

    # Turn a resolved user into the visitor name shown in the inbox.
    attr_accessor :visitor_label

    # Turn a resolved user into the attribution stored on an agent's message.
    # Every reply carries this, so a thread with several teammates stays
    # legible.
    attr_accessor :agent_label

    # What visitors see as the sender of an agent message. Receives the
    # stored agent_label; return it unchanged (default), a first name, or a
    # constant like "Support team" to keep agents anonymous.
    attr_accessor :agent_display_name

    # Widget copy. nil uses the localized defaults. reply_time_text is the
    # honest line under the greeting — "We usually reply within a few hours."
    # A String, or a callable receiving the request: one app serving both an
    # in-app widget and an embedded one on a marketing site needs to greet
    # those visitors differently.
    attr_accessor :greeting, :reply_time_text, :launcher_label

    # Optional customer-facing avatar shown in the widget header. Use a URL
    # string, or a callable receiving the request for tenant-specific branding.
    # nil keeps the text-only header.
    attr_accessor :avatar_url

    # The name of the person who answers, e.g. "Ada". The header then reads
    # "Ada from Your App", and the greeting comes from Ada instead of "Support".
    # Goes well with a photo in avatar_url. Name someone who really answers: if
    # a bot does, say so instead. A String, or a callable receiving the request.
    # nil shows the app's name. Replies keep their own author's name
    # (agent_display_name).
    attr_accessor :greeter

    # Brand color for the widget (launcher, header, visitor bubbles, send
    # button) as a hex value, e.g. "#7c3aed". The widget picks black or white
    # text automatically for contrast. nil keeps the built-in blue. A callable
    # receiving the request works too.
    attr_accessor :accent_color

    # The floating launcher bubble. Set false to open the widget only from
    # your own elements carrying `data-livechat-open`. Also accepts a callable
    # receiving the request, for a host that wants the bubble on one surface
    # and its own opener on another.
    attr_accessor :show_launcher

    # A short line beside the launcher, e.g. "Hi! Do you have a question?", with
    # the avatar and the name from the header. Pressing it opens the chat.
    # Computers only, and only for someone with no conversation yet. Closing it,
    # or opening the chat, ends it for that browser session. nil, the default,
    # shows nothing. A String, or a callable receiving the request.
    attr_accessor :launcher_greeting

    # Origins allowed to embed the widget on pages this app does not render —
    # a static marketing site that proxies `mount_path` through to this app,
    # say. An Array of origins ("https://example.com"), or a callable
    # receiving the request and returning one.
    #
    # Such a page cannot carry a Rails CSRF token, so a matching request is
    # exempted from forgery protection. That exemption rests on the Origin
    # header, which the browser sets and script cannot forge, and applies only
    # to the widget's own visitor endpoints — never to the inbox. A request
    # arriving without an Origin at all (curl, a server-side client) is never
    # embedded and keeps the full check.
    attr_accessor :allowed_embed_origins

    # Email addresses to notify when a visitor writes and nobody has read it —
    # an array, or a callable returning one. nil disables the built-in email.
    # A callable taking one argument receives the conversation, so a
    # multi-tenant app can email that tenant's team:
    # ->(conversation) { Organization.find_by_gid(conversation.tenant)&.admin_emails }
    attr_accessor :agent_emails

    # From-address for the built-in notification emails. Required for any
    # email to be sent.
    attr_accessor :mailer_from

    # A layout of the host's, e.g. "mailer", to send the visitor's reply email
    # as HTML inside it, alongside the plain text. nil sends plain text only.
    # The team's email stays plain text either way.
    attr_accessor :mailer_layout

    # Called with each saved Livechat::Message — wire up Slack, Noticed,
    # push… Runs inline after save; keep it fast or hand off to a job.
    attr_accessor :on_visitor_message, :on_agent_message

    # Per-IP throttle for the public endpoints, as keyword arguments for
    # Rails' rate limiter (Rails 7.2+; ignored on 7.1). nil disables it.
    attr_accessor :rate_limit

    # How many new conversations one guest address may start per day, kept as
    # a counter in Rails.cache (the address is rate_limit's `by:` when set,
    # else the request IP). Replies in an existing conversation and signed-in
    # visitors are never counted. Off (nil) by default: behind a proxy that
    # hides the visitor's IP, every guest would share one address and one
    # count. Set it once that address is the visitor's own, or give
    # rate_limit a `by:`. Needs a shared cache store; with a null store
    # nothing is counted.
    attr_accessor :guest_conversations_per_day

    # Let visitors and agents attach files to messages. Requires Active
    # Storage in the host app (rails active_storage:install); silently
    # ignored when it isn't present, so the widget keeps working. Set false
    # to turn attachments off even where Active Storage exists.
    attr_accessor :attach_files

    # Whether visitors who are not signed in may attach files and record
    # audio. false hides both buttons from them and refuses their uploads;
    # signed-in visitors and agents keep them, and a guest still sees what an
    # agent sends. Worth turning off where anyone can write, such as a
    # marketing site: a guest's upload lands in your storage.
    attr_accessor :guest_attachments

    # Whether a visitor who is not signed in must leave an email address with
    # their first message. true puts the field in the message box and refuses a
    # first message without one, so every conversation can be answered after the
    # visitor has gone. Later messages never ask, and signed-in visitors are
    # never asked. Off by default: it costs you whoever will not leave one.
    attr_accessor :guest_email_required

    # Named Active Storage service for chat attachments. nil uses the host
    # app's default service; set this to route files to a dedicated bucket,
    # folder, or provider-specific service entry.
    attr_accessor :storage_service

    # Cap on attachments per message, on the size of each file (bytes), and
    # an optional content-type allowlist (nil accepts any type). Enforced on
    # the server; a rejected upload comes back as a validation error.
    attr_accessor :max_attachments, :max_attachment_size, :allowed_attachment_types

    # Push new messages over Action Cable instead of waiting for the next
    # poll. Opt-in and off by default: polling stays the transport, so a
    # host that never mounts a cable keeps working; when on (and Action Cable
    # is present) a new message nudges the widget and the inbox to refresh at
    # once. Requires `/cable` mounted in the host's routes.
    attr_accessor :action_cable

    # Where the host mounts Action Cable. Only consulted when action_cable is
    # on. Keep in sync with the `mount ActionCable... => "/cable"` in routes.
    attr_accessor :action_cable_url

    # Where the engine is mounted. The widget calls paths under it, so keep
    # this in sync with the `mount` line in your routes.
    attr_accessor :mount_path

    # The chat as a page of its own — a URL a visitor can bookmark, that the
    # reply email links to, and that the panel's "open as a page" icon opens.
    # It shows whoever loads it their own conversation, resolved the same way
    # the widget resolves it (signed-in id or guest cookie); the URL never
    # names a conversation. nil serves the engine's page at
    # `<mount_path>/chat`. A path or URL of your own (a page rendering
    # `livechat_chat` in your layout) takes its place, and the engine's page
    # redirects there. false turns the page off.
    #
    # Also a callable receiving the request, for a page that exists on one
    # surface only: a marketing site embedding the widget can't serve a page
    # that lives behind the app's sign-in. The reply email has no request, so
    # there the callable gets one rebuilt from the page the visitor last wrote
    # from — that URL, its host and the Origin a browser on it sends. No
    # cookies, no session, no other headers.
    attr_accessor :chat_path

    # How long a guest's visitor cookie (livechat_vid) lives, counted from their
    # latest message: it is set again every time they write. A duration
    # (13.months) or seconds. nil keeps Rails' permanent cookie, 20 years. The
    # cookie is a guest's only key to their thread, so a lifetime shorter than
    # the thread's own leaves them unable to read the replies to it.
    attr_accessor :guest_cookie_expires_in

    # Show visitors a "Seen" mark under their last message once an agent has
    # read it. Off by default: a team that reads first and answers later would
    # otherwise look like it is ignoring the visitor. Agents always see when
    # the visitor read their reply, whatever this says.
    attr_accessor :show_seen_to_visitors

    def initialize
      @app_name = nil
      @enabled = ->(_request) { true }
      @authorize_agent = ->(_request) { Rails.env.development? }
      @agent_layout = DEFAULT_AGENT_LAYOUT
      @base_controller_class = 'ActionController::Base'
      @current_user = ->(_request) {}
      @tenant = nil
      @find_visitor = nil
      @visitor_label = ->(user) { user.try(:name).presence || user.try(:email).presence || user.to_s }
      @agent_label = ->(user) { user.try(:name).presence || user.try(:email).presence || user.to_s }
      @agent_display_name = ->(label) { label }
      @greeting = nil
      @reply_time_text = nil
      @launcher_label = nil
      @avatar_url = nil
      @greeter = nil
      @accent_color = nil
      @show_launcher = true
      @launcher_greeting = nil
      @allowed_embed_origins = []
      @agent_emails = nil
      @mailer_from = nil
      @mailer_layout = nil
      @on_visitor_message = ->(_message) {}
      @on_agent_message = ->(_message) {}
      @rate_limit = { to: 30, within: 60 }
      @guest_conversations_per_day = nil
      @mount_path = '/livechat'
      @chat_path = nil
      @guest_cookie_expires_in = nil
      @show_seen_to_visitors = false
      @attach_files = true
      @guest_attachments = true
      @guest_email_required = false
      @storage_service = nil
      @max_attachments = 5
      @max_attachment_size = 10 * 1024 * 1024
      @allowed_attachment_types = nil
      @action_cable = false
      @action_cable_url = '/cable'
    end

    def widget_endpoint = "#{mount_path.chomp('/')}/widget"

    # The engine's own chat page, whatever chat_path says.
    def engine_chat_path = "#{mount_path.chomp('/')}/chat"

    def agent_email_list(conversation = nil)
      list = agent_emails
      if list.respond_to?(:call)
        # Proc#call is variadic and always reports -1, so ask a proc itself.
        arity = list.respond_to?(:arity) ? list.arity : list.method(:call).arity
        list = arity.zero? ? list.call : list.call(conversation)
      end
      Array(list).compact_blank
    end

    def emails_enabled? = mailer_from.present?

    def lookup_visitor(id)
      return if find_visitor.nil? || id.blank?

      visitor = find_visitor.call(id.to_s)
      visitor if visitor.respond_to?(:id) && visitor.id.present?
    end
  end
end
