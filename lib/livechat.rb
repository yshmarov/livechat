# frozen_string_literal: true

require 'livechat/version'
require 'livechat/configuration'
require 'livechat/ractor_support'
require 'livechat/widget'
require 'livechat/widget_helper'
require 'livechat/attachment_policy'
require 'livechat/notifications'
require 'livechat/has_livechat'
require 'livechat/seeds'
require 'livechat/engine'

# Live chat for Rails. A floating widget lets visitors — signed-in or
# anonymous — message your team; your team answers from a built-in inbox at
# the mount path, every reply signed with its author. Conversations live in
# your own database. When nobody is around, visitors leave an email and the
# thread continues there. No third-party script, no separate service.
module Livechat
  TENANT_ENV_KEY = 'livechat.tenant'

  class << self
    def config
      @config ||= Configuration.new
    end

    def configure
      yield config
    end

    # Can this request see the widget and write messages? Checked on the
    # server for every widget endpoint and by the helper before rendering.
    def enabled?(request)
      !!config.enabled.call(request) && tenant_resolved?(request)
    end

    # The engine's public surface: the widget script, the embed bootstrap, the
    # visitor API and the attachment route. All of them answer with JavaScript,
    # JSON or a file, and none of them need a Rails session.
    #
    # Exposed because a host usually has session, CSP or caching rules written
    # for its own HTML pages, and applying those here costs every visitor a
    # cookie for a request that never had a use for one.
    def public_paths
      mount = config.mount_path.chomp('/')
      ["#{mount}/widget.js", "#{mount}/embed.js", "#{mount}/widget/", "#{mount}/attachments/"]
    end

    # Where the visitor's chat lives as a page, or nil when chat_path is false.
    # Link to it from your own nav:
    #
    #   link_to "Support chat", Livechat.chat_path(locale: I18n.locale)
    #
    # The engine's page doesn't run your locale switching, so pass the locale
    # for any app that isn't single-language. Pass the request too when
    # config.chat_path is a callable that varies by surface.
    def chat_path(locale: nil, request: nil)
      setting = resolve(config.chat_path, request)
      path = case setting
             when false then return
             when nil then config.engine_chat_path
             else setting.to_s
             end
      return path if locale.blank?

      "#{path}#{path.include?('?') ? '&' : '?'}locale=#{URI.encode_www_form_component(locale.to_s)}"
    end

    # Where an agent writes to a visitor first — link to it from your own admin
    # page for that user. Needs config.find_visitor; the inbox opens the
    # visitor's existing thread instead when they have one.
    #
    #   link_to "Message in chat", Livechat.new_conversation_path(user)
    def new_conversation_path(visitor)
      id = visitor.respond_to?(:id) ? visitor.id : visitor
      "#{config.mount_path.chomp('/')}/new?#{URI.encode_www_form(visitor_id: id)}"
    end

    # The app's locale for a language tag from a page or a browser, or nil if it
    # has none. A region the app lacks falls back to its language: de-AT to de.
    def available_locale(tag)
      tag = tag.to_s.tr('_', '-').downcase
      known = I18n.available_locales.index_by { |locale| locale.to_s.tr('_', '-').downcase }
      known[tag] || known[tag.split('-').first]
    end

    # Resolve a setting that may be a plain value or a per-request callable.
    def resolve(value, request)
      value.respond_to?(:call) ? value.call(request) : value
    end

    # The per-request widget settings a host may vary by surface. Resolved by
    # the helper and by the embed script, so both routes see the same values.
    def settings_for(request)
      {
        greeting: resolve(config.greeting, request),
        reply_time_text: resolve(config.reply_time_text, request),
        launcher_label: resolve(config.launcher_label, request),
        launcher_greeting: resolve(config.launcher_greeting, request),
        show_launcher: resolve(config.show_launcher, request),
        accent_color: resolve(config.accent_color, request),
        avatar_url: resolve(config.avatar_url, request).to_s.presence,
        greeter: resolve(config.greeter, request).presence,
        chat_url: chat_path(request:)
      }
    end

    # Is this request coming from a page on an allowlisted external origin?
    #
    # Only ever true for a request the browser stamped with a matching Origin.
    # A missing Origin is not a match: a non-browser client must not inherit a
    # browser-guaranteed exemption.
    def embedded?(request)
      origin = request.origin.presence
      return false unless origin

      allowed = resolve(config.allowed_embed_origins, request)
      Array(allowed).any? { |candidate| candidate.to_s.chomp('/') == origin.chomp('/') }
    end

    # Can this request work the inbox? Checked by every inbox action.
    # The class Livechat::DashboardController inherits from. Resolved on every
    # call rather than memoized, so a host that reassigns base_controller_class
    # in a reloadable initializer is not pinned to a stale, unloaded constant.
    def base_controller
      config.base_controller_class.to_s.constantize
    end

    def agent?(request)
      !!config.authorize_agent.call(request) && tenant_resolved?(request)
    end

    # The tenant key for this request, or nil for the single shared desk.
    # Normalized to a string so `where(tenant:)` matches whether the resolver
    # returns a GlobalID, an integer id or a slug; blank becomes nil.
    # The resolver runs once per request: `enabled?`, `agent?` and the
    # controllers all ask, and a resolver may query the database. The answer,
    # nil included, is kept in the Rack env, so set whatever the resolver reads
    # before anything in the request asks.
    def tenant(request)
      return unless tenancy?

      env = request.env
      return env[TENANT_ENV_KEY] if env.key?(TENANT_ENV_KEY)

      env[TENANT_ENV_KEY] = config.tenant.call(request).presence&.to_s
    end

    # Tenancy is on only when config.tenant is a resolver; nil is the default.
    def tenancy?
      config.tenant.respond_to?(:call)
    end

    # With tenancy on, a request the resolver can't place is turned away
    # rather than shown the threads that have no tenant.
    def tenant_resolved?(request)
      !tenancy? || tenant(request).present?
    end

    # The conversations belonging to a host record, keyed by its GlobalID —
    # the documented tenant convention. The `has_livechat` concern is built
    # on this.
    def for(record)
      return Conversation.none if record.respond_to?(:persisted?) && !record.persisted?

      Conversation.for_tenant(record.respond_to?(:to_gid) ? record.to_gid.to_s : record.to_s)
    end

    # The Action Cable stream that nudges the inbox. One per tenant, so an
    # agent never hears about another tenant's messages; the shared desk keeps
    # the name it always had.
    def inbox_stream(tenant)
      tenant.present? ? "livechat:inbox:#{tenant}" : 'livechat:inbox'
    end

    # File attachments are on only when the host has Active Storage AND hasn't
    # switched them off. Guards every attachment path so the widget degrades
    # to text-only rather than erroring where Active Storage is absent.
    def attachments_enabled?
      config.attach_files && Message.attachments_supported?
    end

    # Can this visitor attach files and record audio? Guests can be kept to
    # text with config.guest_attachments; agents are never asked.
    def visitor_attachments_enabled?(signed_in:)
      !!(attachments_enabled? && (signed_in || config.guest_attachments))
    end

    # Realtime push is opt-in and needs Action Cable loaded. Off by default:
    # the widget and inbox poll, and only speed up when a host turns this on.
    def action_cable_enabled?
      config.action_cable && defined?(ActionCable) ? true : false
    end

    # Signs the Action Cable stream names handed to clients, so a subscriber
    # can only listen to a conversation the server already let it see — the
    # widget receives its stream token through the gated /conversation
    # endpoint, never guessing one. Same idea as Turbo's signed streams.
    def stream_verifier
      @stream_verifier ||= Rails.application.message_verifier('livechat/stream')
    end

    def sign_stream(name)
      stream_verifier.generate(name.to_s)
    end

    def verify_stream(token)
      stream_verifier.verify(token.to_s)
    rescue StandardError
      nil
    end

    def app_name
      config.app_name.presence || rails_app_name
    end

    # Who a reply is from, as stored on the message. An agent the host cannot
    # name, or no agent at all (an inbox behind HTTP basic), replies as the
    # localized "Support".
    def agent_label_for(agent)
      label = (config.agent_label.call(agent).presence if agent)
      label || I18n.t(:team, scope: :livechat, default: 'Support')
    end

    # The public face of an agent message. Blank display names fall back to
    # a localized "Support", so visitors always see a sender.
    def display_name_for(agent_label)
      name = config.agent_display_name.call(agent_label).presence
      name || I18n.t(:team, scope: :livechat, default: 'Support')
    end

    private

    # The application's module name, verbatim ("EthicsPortal", "SupeRails") —
    # no inflection games. Set config.app_name for anything fancier.
    def rails_app_name
      Rails.application.class.module_parent_name
    rescue StandardError
      'this app'
    end
  end
end
