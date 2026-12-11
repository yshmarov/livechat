# frozen_string_literal: true

module Livechat
  module InboxHelper
    # The labels dashboard.js renders with, from the engine's translations, so
    # the inbox speaks the request's locale without a second copy of them.
    STRINGS = {
      conversations: 'Conversations',
      site: 'Site',
      all_sites: 'All sites',
      search: 'Search',
      empty: 'Nothing here. When a visitor writes, the conversation lands on this page.',
      newer: 'Newer',
      older: 'Older',
      current_chat: 'Current chat',
      back: 'All conversations',
      select_conversation: 'Select a conversation',
      select_conversation_hint: 'Open a chat from the list to read context and reply.',
      visitor_typing: 'Visitor is typing...',
      reply_placeholder: 'Write your reply…',
      first_message_placeholder: 'Write your message…',
      attach: 'Attach files',
      send: 'Send',
      record_audio: 'Record audio',
      stop_recording: 'Stop recording',
      cancel_recording: 'Cancel recording',
      recording: 'Recording %{time}',
      microphone_denied: 'Microphone access was blocked. Allow microphone access in your browser and try again.',
      microphone_error: 'Could not start audio recording.',
      seen: 'Seen',
      notify: 'Desktop notifications',
      new_message_from: 'New message from %{name}'
    }.freeze

    # Everything dashboard.js needs to render one inbox page: which page it is,
    # where the JSON API lives, the CSRF token for writes (here rather than in
    # a meta tag, which a host layout may not carry) and the labels. Rendered
    # into the page by livechat/shared/_dashboard.
    def livechat_inbox_config(mode, **extra)
      strings = STRINGS.to_h { |key, default| [key, t("livechat.dashboard.#{key}", default: default)] }
      Livechat::Conversation::STATUSES.each do |status|
        strings[:"status_#{status}"] = t("livechat.statuses.#{status}", default: status.humanize)
      end

      {
        mode: mode,
        api: "#{root_path.chomp('/')}/inbox",
        inbox_path: conversations_path.chomp('/').presence || '/',
        csrf_token: form_authenticity_token,
        locale: I18n.locale,
        attachments: Livechat.attachments_enabled?,
        strings: strings,
        **extra
      }
    end

    # The config as an inline JSON block, safe inside <script>: json_escape
    # turns <, > and & into \u escapes, so no value can close the tag early.
    def livechat_inbox_config_tag(config)
      tag.script(raw(json_escape(config.to_json)), type: 'application/json', data: { livechat_inbox: '' })
    end
  end
end
