# frozen_string_literal: true

require 'json'
require 'digest'

module Livechat
  # Serves the self-contained browser widget. The JavaScript is plain ES (no
  # framework, no build step) and styles itself inline, so it drops into any
  # Rails app regardless of its CSS or JS setup. It lives under lib/ (not
  # app/assets/) so a host that runs an asset pipeline never ingests it.
  module Widget
    SOURCE = File.expand_path('widget.js', __dir__).freeze
    DASHBOARD_SOURCE = File.expand_path('dashboard.js', __dir__).freeze
    DASHBOARD_STYLESHEET_SOURCE = File.expand_path('dashboard.css', __dir__).freeze

    # Right-to-left scripts, so the chat renders mirrored for those locales.
    # Matched on the language subtag, so region variants ("ar-EG") count too.
    RTL_LANGUAGES = %w[ar arc ckb dv fa ha he ks ku ps sd ug ur yi].freeze

    class << self
      def javascript
        @javascript ||= File.read(SOURCE)
      end

      def dashboard_javascript
        @dashboard_javascript ||= File.read(DASHBOARD_SOURCE)
      end

      def dashboard_stylesheet
        @dashboard_stylesheet ||= File.read(DASHBOARD_STYLESHEET_SOURCE)
      end

      # Content fingerprints for cache-busting script URLs: a changed file is
      # a changed URL, so no browser can ever run stale widget code — Safari
      # has been caught ignoring must-revalidate on same-URL scripts.
      def fingerprint
        @fingerprint ||= Digest::MD5.hexdigest(javascript)
      end

      def dashboard_fingerprint
        @dashboard_fingerprint ||= Digest::MD5.hexdigest(dashboard_javascript)
      end

      def dashboard_stylesheet_fingerprint
        @dashboard_stylesheet_fingerprint ||= Digest::MD5.hexdigest(dashboard_stylesheet)
      end

      # The two <script> tags the helper renders.
      #
      # The config rides in a `type="application/json"` block: it is *data*,
      # not code, so the browser never executes it and Turbo never tries to
      # re-run it on a soft visit — which means it needs no CSP nonce and the
      # widget can re-read the *current* page's config on every `turbo:load`.
      #
      # The code is a same-origin `src` script served by the engine — NOT
      # inlined. Under a nonce-based CSP, Turbo Drive body swaps re-run body
      # scripts against the *original* page's CSP header, so a fresh inline
      # nonce gets refused; a same-origin src is covered by `'self'` on every
      # visit. `nonce:` is still stamped for hosts whose script-src has no
      # 'self'; pass nil when the app has no nonce.
      def snippet(locale:, authenticated:, settings: nil, nonce: nil)
        json = config_json(locale:, authenticated:, settings:)
        nonce_attr = nonce ? %( nonce="#{nonce}") : ''

        %(<script type="application/json" data-livechat-config>#{json}</script>) +
          %(<script src="#{script_src}" defer#{nonce_attr} data-livechat-widget></script>)
      end

      # The same two tags, assembled by the browser instead of by a Rails
      # template. A page this app does not render — a static marketing site
      # proxying the mount path through to Rails — gets the widget from one
      # plain <script src>, and never reproduces the config block itself.
      #
      # guest_thread says whether this browser holds a guest's visitor cookie,
      # which only sending a message sets. Without one there is no thread to ask
      # about, and the widget skips its first request. Only embed.js passes it:
      # it is never cached, so the hint is never stale. A page this app renders
      # may be, so livechat_tag leaves it unknown and the widget asks.
      def embed_javascript(locale:, authenticated:, settings: nil, guest_thread: nil)
        <<~JS
          /* livechat embed */
          (function () {
            if (window.__livechatEmbedded) return;
            window.__livechatEmbedded = true;

            var config = document.createElement("script");
            config.type = "application/json";
            config.setAttribute("data-livechat-config", "");
            config.textContent = JSON.stringify(#{config_json(locale:, authenticated:, settings:, guest_thread:)});
            document.head.appendChild(config);

            var widget = document.createElement("script");
            widget.src = #{script_src.to_json};
            widget.setAttribute("data-livechat-widget", "");
            document.head.appendChild(widget);
          })();
        JS
      end

      def config_json(locale:, authenticated:, settings: nil, guest_thread: nil)
        config = Livechat.config
        settings ||= Livechat.settings_for(nil)
        payload = {
          endpoint: config.widget_endpoint,
          locale: locale.to_s,
          rtl: rtl?(locale),
          authenticated: authenticated ? true : false,
          guestThread: guest_thread,
          launcher: settings[:show_launcher] ? true : false,
          appName: Livechat.app_name,
          title: title(settings),
          avatarUrl: settings[:avatar_url],
          accentColor: settings[:accent_color],
          attachments: Livechat.visitor_attachments_enabled?(signed_in: authenticated),
          maxAttachments: config.max_attachments,
          guestEmailRequired: config.guest_email_required ? true : false,
          chatUrl: settings.key?(:chat_url) ? settings[:chat_url] : Livechat.chat_path,
          labels: labels(settings)
        }
        # Escape "</" so a value can't close the <script> block early.
        payload.to_json.gsub('</', '<\/')
      end

      def rtl?(locale)
        RTL_LANGUAGES.include?(locale.to_s.downcase.split(/[-_]/).first)
      end

      private

      def title(settings)
        return Livechat.app_name unless settings[:greeter]

        t(:greeter_title, '%{name} from %{app}', name: settings[:greeter], app: Livechat.app_name)
      end

      def script_src
        "#{Livechat.config.mount_path.chomp('/')}/widget.js?v=#{fingerprint}"
      end

      # Every user-facing string in the widget, resolved through Rails I18n so
      # the chat follows the app's current locale. Each lookup carries an
      # English default, so the widget stays fully worded even when a key is
      # missing for the active locale.
      def labels(settings)
        {
          launcher: settings[:launcher_label].presence || t(:launcher, 'Chat with us'),
          greeting: settings[:greeting].presence || t(:greeting, 'Hi! How can we help?'),
          launcherGreeting: settings[:launcher_greeting].presence,
          replyTime: settings[:reply_time_text].presence ||
            t(:reply_time, 'We usually reply within a few hours.'),
          placeholder: t(:placeholder, 'Write a message…'),
          send: t(:send, 'Send'),
          close: t(:close, 'Close'),
          you: t(:you, 'You'),
          team: t(:team, 'Support'),
          greeter: settings[:greeter] || t(:team, 'Support'),
          emailPrompt: t(:email_prompt, 'Get a copy of our reply by email:'),
          emailPlaceholder: t(:email_placeholder, 'you@example.com'),
          emailSave: t(:email_save, 'Save'),
          emailSaved: t(:email_saved, 'We will also reply by email.'),
          emailLabel: t(:email_label, 'Your email, for our reply'),
          emailRequired: t(:email_required,
                           'Not sent yet. Enter a valid email address so that we can answer you.'),
          emailConfirmed: t(:email_confirmed, 'We will reply here and to %{email}.'),
          eventResolved: t(:event_resolved, 'Resolved for now. Send another message whenever you need help.'),
          eventReopened: t(:event_reopened, 'Conversation reopened'),
          errorSend: t(:error_send, 'Could not send. Please try again.'),
          unreadAria: t(:unread_aria, 'unread messages'),
          attach: t(:attach, 'Attach files'),
          recordAudio: t(:record_audio, 'Record audio'),
          stopRecording: t(:stop_recording, 'Stop recording'),
          cancelRecording: t(:cancel_recording, 'Cancel recording'),
          recording: t(:recording, 'Recording %{time}'),
          microphoneDenied: t(:microphone_denied,
                              'Microphone access was blocked. Allow microphone access in your browser and try again.'),
          microphoneError: t(:microphone_error, 'Could not start audio recording.'),
          removeFile: t(:remove_file, 'Remove file'),
          attachmentError: t(:attachment_error, 'Some files could not be sent.'),
          expand: t(:expand, 'Expand'),
          collapse: t(:collapse, 'Collapse'),
          openPage: t(:open_page, 'Open as a page'),
          typing: t(:typing, '%{name} is typing...', name: t(:team, 'Support')),
          seen: t(:seen, 'Seen')
        }
      end

      def t(key, default, **args)
        I18n.t(key, scope: :livechat, default: default, **args)
      end
    end
  end
end
