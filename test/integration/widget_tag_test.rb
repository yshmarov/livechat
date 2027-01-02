# frozen_string_literal: true

require 'test_helper'

class WidgetTagTest < ActionDispatch::IntegrationTest
  test 'renders the config block and a nonced same-origin script' do
    get '/sample'
    assert_includes response.body, 'data-livechat-config'
    assert_includes response.body, '<script src="/livechat/widget.js?v='
    assert_includes response.body, 'nonce="testnonce"'
    assert_includes response.body, '"authenticated":false'
  end

  test 'marks signed-in visitors as authenticated' do
    sign_in!
    get '/sample'
    assert_includes response.body, '"authenticated":true'
  end

  test 'serves the widget code as same-origin JavaScript with an ETag' do
    get '/livechat/widget.js'
    assert_response :ok
    assert_equal 'text/javascript', response.media_type
    assert_includes response.body, 'livechat widget'
    assert response.headers['ETag'].present?
  end

  test 'widget CSS defends its composer and uses the admin chat color pattern' do
    get '/livechat/widget.js'

    assert_includes response.body, 'border:none!important'
    assert_includes response.body, 'box-shadow:none!important'
    assert_includes response.body, 'background:var(--lvc-surface);display:flex;flex-direction:column;gap:4px'
    assert_includes response.body, 'align-self:flex-start;background:var(--lvc-bg)'
    assert_includes response.body, 'formatMessageTime(message.at)'
  end

  test 'fingerprinted URL gets immutable caching' do
    get "/livechat/widget.js?v=#{Livechat::Widget.fingerprint}"
    assert_includes response.headers['Cache-Control'], 'public'

    get '/livechat/widget.js?v=stale'
    assert_not_includes response.headers['Cache-Control'].to_s, 'max-age=31556952'
  end

  test 'renders nothing when disabled' do
    Livechat.config.enabled = ->(_request) { false }
    get '/sample'
    refute_includes response.body, 'data-livechat-config'
  end

  test 'is rtl for rtl locales' do
    get '/sample', params: {}, headers: {}
    assert_includes response.body, '"rtl":false'

    I18n.with_locale(:ar) do
      assert_includes Livechat::Widget.config_json(locale: :ar, authenticated: false), '"rtl":true'
    end
  end

  test 'escapes </script> inside config values' do
    Livechat.config.greeting = 'hi </script><script>alert(1)'
    get '/sample'
    # ActiveSupport's to_json escapes "<" as <, so a value can never
    # close the <script> block early.
    refute_includes response.body, 'hi </script>'
    assert_includes response.body, 'hi \u003c/script'
  end

  test 'accent_color rides the widget config' do
    get '/sample'
    assert_includes response.body, '"accentColor":null'

    Livechat.config.accent_color = '#7c3aed'
    get '/sample'
    assert_includes response.body, '"accentColor":"#7c3aed"'
  end

  test 'avatar_url rides the widget config and can resolve from the request' do
    get '/sample'
    assert_includes response.body, '"avatarUrl":null'

    Livechat.config.avatar_url = '/support-avatar.png'
    get '/sample'
    assert_includes response.body, '"avatarUrl":"/support-avatar.png"'

    Livechat.config.avatar_url = ->(request) { "/avatars#{request.path}.png" }
    get '/sample'
    assert_includes response.body, '"avatarUrl":"/avatars/sample.png"'
  end

  test 'a greeter replaces the app name in the header and the team above the greeting' do
    Livechat.config.app_name = 'Acme'
    get '/sample'
    assert_equal %w[Acme Support], title_and_greeter

    Livechat.config.greeter = ->(request) { 'Ada' if request.path == '/sample' }
    get '/sample'
    assert_equal ['Ada from Acme', 'Ada'], title_and_greeter

    get '/livechat/embed.js'
    assert_includes response.body, '"title":"Acme"', 'the callable names nobody here'
  end

  test 'the launcher greeting is off until a text is set, for every page or for some' do
    get '/sample'
    assert_includes response.body, '"launcherGreeting":null'

    Livechat.config.launcher_greeting = ->(request) { 'Questions?' if request.path == '/sample' }
    get '/sample'
    assert_includes response.body, '"launcherGreeting":"Questions?"'

    get '/livechat/embed.js'
    assert_includes response.body, '"launcherGreeting":null'
  end

  test 'widget renders a resilient customer-facing avatar in the header' do
    get '/livechat/widget.js'

    assert_includes response.body, 'avatar.id = "lvc-avatar"'
    assert_includes response.body, 'avatar.referrerPolicy = "no-referrer"'
    assert_includes response.body, 'avatar.addEventListener("error"'
    assert_includes response.body,
                    '#lvc-avatar{width:44px;height:44px;flex:0 0 44px;border-radius:50%;object-fit:cover}'
    refute_includes response.body, 'border:2px solid rgba(255,255,255,.35)'
  end

  test 'livechat_button renders a plain opener' do
    get '/sample'
    assert_includes response.body, 'data-livechat-open'
    assert_includes response.body, '>Chat with us</button>'
  end

  test 'livechat_button can prefill the composer' do
    get '/sample'
    assert_includes response.body, 'data-livechat-message="I need help with order #123"'
    assert_includes response.body, '>Ask about order</button>'
  end

  test 'the stable opener and JavaScript API keys stay exact' do
    assert_includes Livechat::Widget.javascript,
                    'window.Livechat = { open: openPanel, close: closePanel }'

    get '/sample'
    assert_includes response.body, 'data-livechat-open'
    assert_includes response.body, 'data-livechat-message='
  end

  private

  def title_and_greeter
    config = JSON.parse(css_select('script[data-livechat-config]').sole.text)
    [config['title'], config['labels']['greeter']]
  end
end
