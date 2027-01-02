# frozen_string_literal: true

Livechat.configure do |config|
  # Shown in the widget header and in notification emails. Defaults to your
  # Rails application name.
  # config.app_name = "My App"

  # Who sees the widget and can write. Return false to hide and reject for
  # this request. Defaults to everyone.
  # config.enabled = ->(request) { true }

  # Who can answer at the mount path. Defaults to development only — override
  # before deploying.
  # config.authorize_agent = ->(request) { request.env["warden"]&.user&.admin? }
  #
  # Render the inbox inside your app's admin layout. Default: the gem's
  # standalone inbox layout.
  # Two ways to put the inbox inside an admin you already have.
  #
  # The whole stack — your layout, helpers, authentication and any request
  # context your before_actions set up. Only the inbox inherits it; the
  # widget's endpoints stay public, so this cannot gate a visitor's chat.
  # config.base_controller_class = "Admin::BaseController"
  #
  # Or the layout alone:
  # config.agent_layout = "admin/application"

  # Resolve the current user (optional). Return an object responding to #id,
  # or nil. Signed-in visitors keep one conversation across devices; guests
  # are tracked with a cookie. The same user is the agent when replying.
  #
  # Devise / Warden:
  # config.current_user = ->(request) { request.env["warden"]&.user }
  #
  # Rails 8 built-in auth (bin/rails generate authentication):
  # config.current_user = lambda do |request|
  #   token = request.cookies["session_token"]
  #   Session.find_signed(token)&.user if token
  # end

  # Multi-tenancy (optional): a private desk per tenant — its own visitors,
  # its own inbox, its own notifications. Return an opaque key per request
  # (nil = one shared desk, the default). A GlobalID is the recommended key
  # and matches the `has_livechat` model macro. The same resolver runs for
  # visitors and agents: a visitor's thread and an agent's inbox are both
  # the request's tenant, so authorize_agent should check the agent belongs
  # to it.
  # config.tenant = ->(request) { Current.organization&.to_gid&.to_s }
  #
  # Then, optionally, `organization.livechat_conversations`:
  #   class Organization < ApplicationRecord
  #     has_livechat
  #   end

  # Let agents write first to a signed-in user who never wrote. Receives the
  # id current_user's object returns, as a String; return that user or nil.
  # Link from your admin with Livechat.new_conversation_path(user).
  # config.find_visitor = ->(id) { User.find_by(id: id) }

  # How visitors appear in the inbox.
  # config.visitor_label = ->(user) { user.name.presence || user.email }

  # How agents are attributed on their replies.
  # config.agent_label = ->(user) { user.name.presence || user.email }

  # What visitors see as the sender. Default: the agent_label unchanged.
  # Return a first name, or a constant to keep the team anonymous.
  # config.agent_display_name = ->(label) { label.split.first }

  # Widget copy. nil = localized defaults.
  # config.greeting = "Hi! How can we help?"
  # config.reply_time_text = "We usually reply within a few hours."
  # config.launcher_label = "Chat with us"

  # Optional customer-facing avatar in the widget header. Use a URL string,
  # or resolve one per request (for example, for tenant-specific branding).
  # config.avatar_url = "/support-avatar.png"
  # config.avatar_url = ->(request) { request.env["current_account"]&.support_avatar_url }

  # The person who answers: "Ada from Your App" in the header, and the greeting
  # comes from Ada. nil shows the app's name. Also takes a callable.
  # config.greeter = "Ada"

  # Brand color (hex) for the launcher, header, bubbles and send button.
  # Text flips black/white automatically for contrast. nil = built-in blue.
  # config.accent_color = "#7c3aed"

  # The floating bubble. Set false and open the widget from your own
  # elements carrying data-livechat-open, or window.Livechat.open().
  # config.show_launcher = true

  # A short line beside the bubble, with the name and avatar from the header.
  # Computers only, until the visitor closes it or opens the chat. nil = none.
  # Also takes a callable.
  # config.launcher_greeting = "Hi! Do you have a question?"

  # Email the team when a visitor writes and nobody has read it — one email
  # per unread stretch, not one per message. Both settings are required.
  # config.mailer_from = "chat@example.com"
  # config.agent_emails = ["support@example.com"]
  # config.agent_emails = -> { User.where(admin: true).pluck(:email) }
  # Per tenant, take the conversation:
  # config.agent_emails = ->(conversation) { GlobalID::Locator.locate(conversation.tenant)&.admin_emails }

  # Send the visitor's reply email as HTML too, inside one of your layouts.
  # Plain text only by default; the team's email stays plain text.
  # config.mailer_layout = "mailer"

  # Called with each saved Livechat::Message — notify Slack, push…
  # config.on_visitor_message = ->(message) {}
  # config.on_agent_message = ->(message) {}

  # Per-IP throttle for the widget endpoints (Rails 7.2+; ignored on 7.1).
  # config.rate_limit = { to: 30, within: 1.minute }

  # Daily cap on NEW conversations one guest address may start, counted in
  # Rails.cache (needs a shared store; a null store counts nothing). Replies
  # and signed-in visitors are not capped. Off by default: turn it on only
  # where the request IP is the visitor's own (not a proxy's), or where
  # rate_limit has a `by:`.
  # config.guest_conversations_per_day = 20

  # File attachments. On by default, but only take effect where the app has
  # Active Storage (run `rails active_storage:install` once). Files are served
  # through the engine — gated the same as the chat — never a public blob URL.
  # config.attach_files = true
  # config.guest_email_required = false # true: a guest's first message needs an email address
  # config.guest_attachments = true # false: only signed-in visitors attach files and record audio
  # config.storage_service = nil # e.g. :livechat_uploads from config/storage.yml
  # config.max_attachments = 5
  # config.max_attachment_size = 10.megabytes
  # config.allowed_attachment_types = nil # e.g. %w[image/png image/jpeg application/pdf]

  # Realtime push over Action Cable. Off by default — the widget and inbox
  # poll, which needs nothing from your app. Turn this on to push new messages
  # the instant they arrive; polling stays the fallback. Requires Action Cable
  # mounted (the default `mount ActionCable... => "/cable"` in your routes).
  # config.action_cable = true
  # config.action_cable_url = "/cable"

  # The chat as a page of its own, at /livechat/chat by default: a URL the
  # visitor can bookmark, opened from the panel and the reply email. Point it
  # at a page of yours rendering `livechat_chat`, or false to turn it off.
  # A callable receiving the request varies it by surface.
  # config.chat_path = "/support"

  # How long a guest's cookie lasts, from their latest message. nil (the
  # default) is Rails' permanent cookie: 20 years.
  # config.guest_cookie_expires_in = 13.months

  # Show visitors "Seen" under their latest message once an agent has read
  # it. Off by default; agents always see when a visitor read their reply.
  # config.show_seen_to_visitors = true

  # Default mount path used by `mount_livechat`.
  # Override only if you mount the engine manually.
  # config.mount_path = "/livechat"
end
