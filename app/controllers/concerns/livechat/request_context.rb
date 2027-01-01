# frozen_string_literal: true

require 'uri'

module Livechat
  # Who is asking — visitor or agent — and the gates that answer it.
  #
  # A concern rather than inherited behaviour because the engine has two
  # controller roots: the widget's endpoints hang off ActionController::Base, and
  # the inbox hangs off whatever the host set as `base_controller_class`.
  module RequestContext
    extend ActiveSupport::Concern

    private

    def livechat_agent_layout
      Livechat.config.agent_layout
    end

    def current_visitor
      return @current_visitor if defined?(@current_visitor)

      @current_visitor = Livechat.config.current_user.call(request)
    end

    def current_visitor_id
      current_visitor.respond_to?(:id) ? current_visitor.id.to_s : nil
    end

    # The tenant this request belongs to (nil = the single shared desk).
    def livechat_tenant
      Livechat.tenant(request)
    end

    # Every conversation lookup and create starts here, on both sides of the
    # chat, so a request only ever reaches its own tenant's threads — a
    # cross-tenant id 404s, and a visitor's thread is theirs per tenant.
    def tenant_conversations
      Livechat.tenancy? ? Conversation.for_tenant(livechat_tenant) : Conversation.all
    end

    # The visitor's language. The page's own wins: it names it with ?locale=,
    # and the widget sends it along. Only a page that names none gets the
    # browser's, so the chat never contradicts the page around it.
    def visitor_locale
      requested = params[:locale].presence
      (requested ? Livechat.available_locale(requested) : browser_locale) || I18n.locale
    end

    def browser_locale
      # Browsers list their languages most wanted first.
      request.accept_language.to_s.split(',').first(10)
             .filter_map { |entry| Livechat.available_locale(entry[/[\w-]+/]) }.first
    end

    def require_enabled
      head :forbidden unless Livechat.enabled?(request)
    end

    # Server-side gate for the inbox. Default: development only.
    def require_agent
      return if Livechat.agent?(request)

      render plain: 'Forbidden. Set Livechat.config.authorize_agent to grant access.',
             status: :forbidden
    end

    # Replies are attributed to whoever config.current_user resolves. When an
    # inbox is protected by something user-less (HTTP basic, a VPN), replies
    # still work — anonymously, as "Support".
    def current_agent_id
      current_visitor_id || '0'
    end

    def current_agent_label
      Livechat.agent_label_for(current_visitor)
    end

    def render_rate_limited
      message = I18n.t('livechat.error_rate_limited',
                       default: 'Too many messages. Please wait a moment and try again.')
      render json: { errors: [message] }, status: :too_many_requests
    end

    # The widget sends window.location.href so an agent knows where the visitor
    # got stuck. Store only a normal HTTP(S) location, never credentials,
    # fragments, or query parameters that can carry tokens and customer data.
    def clean_page_url(value)
      raw = value.to_s
      return if raw.blank? || raw.length > 2_048

      uri = URI.parse(raw)
      return unless %w[http https].include?(uri.scheme&.downcase)
      return if uri.host.blank? || uri.userinfo.present?

      uri.query = nil
      uri.fragment = nil
      uri.to_s.first(255)
    rescue URI::InvalidURIError
      nil
    end

    # Guests get a random token — their key to the conversation across
    # visits. Signed-in visitors are keyed by id and only need the cookie to
    # carry a guest history into their account.
    #
    # A value that looks like a stored digest is not a token anyone was
    # given, so it counts as no cookie at all: replaying a leaked digest
    # reaches nothing, and cannot plant a row that shadows the real owner's.
    def visitor_token
      value = cookies[:livechat_vid]
      value unless value.to_s.start_with?(Livechat::Conversation::TOKEN_PREFIX)
    end

    # Set again on every guest message, so a lifetime counts from the last one.
    def ensure_visitor_token
      token = visitor_token.presence || SecureRandom.base58(24)
      cookie = { value: token, httponly: true, same_site: :lax }
      lifetime = Livechat.config.guest_cookie_expires_in
      if lifetime
        cookies[:livechat_vid] = cookie.merge(expires: Time.current + lifetime)
      else
        cookies.permanent[:livechat_vid] = cookie
      end
      token
    end

    # A guest who signed in keeps their thread: adopt cookie-token
    # conversations into the account, then the cookie no longer matters.
    def claim_guest_conversations
      return unless current_visitor_id && visitor_token

      tenant_conversations.claim!(
        visitor_token: visitor_token,
        visitor_id: current_visitor_id,
        visitor_label: Livechat.config.visitor_label.call(current_visitor).presence
      )
    end
  end
end
