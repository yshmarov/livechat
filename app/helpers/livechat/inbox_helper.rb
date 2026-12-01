# frozen_string_literal: true

module Livechat
  module InboxHelper
    # Agents have no avatar images (no FK to host users) — initials in a
    # deterministically colored circle do the job: same label, same color,
    # every page load. Full label rides the title tooltip.
    AVATAR_COLORS = 6

    def livechat_agent_avatar(label)
      initials = label.to_s.split.first(2).map { |word| word[0] }.join.upcase
      initials = label.to_s.first(2).upcase if initials.blank?
      color = label.to_s.each_byte.sum % AVATAR_COLORS

      tag.span(initials, class: "avatar color-#{color}", title: label)
    end

    # Which site a conversation came from, for an app that embeds the widget
    # on sites of its own: the host of the page the visitor last wrote from.
    # nil when that is the host the inbox itself is served on, so an app with
    # one surface shows nothing new. The host only, never the path: the full
    # URL was dropped from the inbox as noise.
    def livechat_site_label(conversation)
      site = livechat_site_of(conversation.page_url)
      site unless site.nil? || site == livechat_site_of(request.url)
    end

    def livechat_site_of(url)
      uri = URI.parse(url.to_s)
      return if uri.host.blank?

      host = uri.host.downcase.delete_prefix('www.')
      uri.port == uri.default_port ? host : "#{host}:#{uri.port}"
    rescue URI::InvalidURIError
      nil
    end

    # A message's attachments, rendered like the widget: images inline as
    # thumbnails, audio as native controls, everything else as a download link.
    # All point at the gated engine route, never a public blob URL.
    def livechat_message_attachments(message)
      attachments = message.attachments_json
      return if attachments.empty?

      tag.div(class: 'atts') do
        safe_join(attachments.map { |attachment| livechat_attachment_link(attachment) })
      end
    end

    # data-* attributes that hand dashboard.js a signed cable stream to watch,
    # or {} when push is off. Merge into the element that already polls, so a
    # nudge just fires its existing refresh sooner.
    def livechat_cable_data(stream_name)
      return {} unless Livechat.action_cable_enabled?

      { 'cable-url' => Livechat.config.action_cable_url,
        'cable-stream' => Livechat.sign_stream(stream_name) }
    end

    def livechat_attachment_link(attachment)
      if attachment[:image]
        link_to image_tag(attachment[:url], alt: attachment[:name], loading: 'lazy'),
                attachment[:url], target: '_blank', rel: 'noopener', class: 'att-img'
      elsif attachment[:audio]
        tag.audio(controls: true, preload: 'metadata', src: attachment[:url],
                  class: 'att-audio', aria: { label: attachment[:name] })
      else
        link_to attachment[:name], attachment[:url],
                target: '_blank', rel: 'noopener', class: 'att-file'
      end
    end
  end
end
