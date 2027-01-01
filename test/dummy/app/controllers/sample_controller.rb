# frozen_string_literal: true

class SampleController < ActionController::Base
  # embed.js sets a script's text and src, which Trusted Types allow only
  # through a policy, so its page leaves them unenforced.
  content_security_policy(only: :embedded) { |policy| policy.require_trusted_types_for }

  before_action { response.headers['Permissions-Policy'] = 'microphone=()' if params[:microphone] == 'off' }

  # A host page carrying the widget, like any layout that renders livechat_tag.
  def show
    render inline: <<~ERB
      <!DOCTYPE html>
      <html>
        <head><%= csrf_meta_tags %></head>
        <body>
          <h1>Sample page</h1>
          <a href="#" id="custom-opener" data-livechat-open>Chat</a>
          <a href="#" id="styled-opener" data-livechat-open data-livechat-badge-class="host-badge">Help</a>
          <a href="#livechat" id="hash-opener">Contact support</a>
          <%= livechat_button(class: "btn") %>
          <%= livechat_button("Ask about order", message: "I need help with order #123") %>
          <%= livechat_tag %>
        </body>
      </html>
    ERB
  end

  # A page this app does not render: what a static marketing site serves. No
  # helper, no config block, no CSRF meta tag; only the embed script, under the
  # base styles a Tailwind site ships.
  def embedded
    render html: <<~HTML.html_safe
      <!DOCTYPE html>
      <html>
        <head>
          <style>img, svg, video { display: block; max-width: 100%; height: auto; }</style>
        </head>
        <body>
          <h1>Marketing page</h1>
          <script src="/livechat/embed.js" defer></script>
        </body>
      </html>
    HTML
  end

  # A host page of its own with the chat in it (livechat_chat), under a tall
  # page so a test can tell the page still scrolls.
  def support
    render inline: <<~ERB
      <!DOCTYPE html>
      <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <%= csrf_meta_tags %>
        </head>
        <body>
          <h1>Support</h1>
          <a href="#" id="custom-opener" data-livechat-open data-livechat-message="About my invoice">Ask</a>
          <%= livechat_chat id: "host-chat", style: "height: 500px" %>
          <div style="height: 2000px">Footer</div>
          <%= livechat_tag %>
        </body>
      </html>
    ERB
  end
end
