# frozen_string_literal: true

require 'test_helper'

class WidgetSystemTest < ApplicationSystemTestCase
  test 'carries a visitor message through the inbox and returns the agent reply' do
    Livechat.config.authorize_agent = ->(_request) { true }
    Livechat.config.attach_files = false

    visit '/sample'
    find('#lvc-launcher').click

    within '#lvc-panel' do
      fill_in 'Write a message…', with: 'I need help with my account.'
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: 'I need help with my account.'
    end

    conversation = Livechat::Conversation.last
    assert_equal 'I need help with my account.', conversation.messages.last.body

    visit "/livechat?conversation_id=#{conversation.id}"
    within '.detail-panel' do
      assert_text 'I need help with my account.'
      fill_in 'Write your reply…', with: 'We found it and fixed the account.'
      click_button 'Send'
      assert_text 'We found it and fixed the account.'
    end

    assert_equal 'agent', conversation.messages.chronological.reload.last.author_type

    visit '/sample'
    assert_selector '#lvc-panel', visible: true
    # The panel is rebuilt on the new page before the widget script finishes.
    # Its header icons were the text "undefined" then, through 1.13.4.
    %w[#lvc-expand #lvc-open-page].each do |button|
      assert_equal '', find(button, visible: :all).text(:all)
    end
    %w[#lvc-launcher #lvc-expand #lvc-open-page #lvc-send].each do |button|
      assert evaluate_script("document.querySelector('#{button} svg') instanceof SVGSVGElement"),
             "#{button} has no drawn icon"
    end
    within '#lvc-panel' do
      assert_selector '.lvc-msg.lvc-agent', text: 'We found it and fixed the account.'
    end

    visit "/livechat?conversation_id=#{conversation.id}"
    within('.status-switch') { click_button 'Resolved' }
    assert_selector '.status-resolved.current'

    visit '/sample'
    assert_selector '#lvc-panel', visible: true
    within '#lvc-panel' do
      assert_selector '.lvc-system', text: 'Resolved for now. Send another message whenever you need help.'
      fill_in 'Write a message…', with: 'Another question: can I change my email?'
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: 'Another question: can I change my email?'
      assert_selector '.lvc-msg.lvc-agent', text: 'We found it and fixed the account.'
    end

    assert conversation.reload.open?
    assert_equal conversation.id, Livechat::Conversation.last.id
    assert_equal 1, Livechat::Conversation.count
    assert_equal 'Another question: can I change my email?', conversation.messages.last.body
  end

  test 'the page hears what the visitor did, and never what they wrote' do
    Livechat.config.attach_files = false
    # Installed before the widget on every page, and kept across them.
    script = page.driver.browser.execute_cdp('Page.addScriptToEvaluateOnNewDocument', source: <<~JS)
      document.addEventListener("livechat", function (event) {
        var heard = JSON.parse(sessionStorage.getItem("heard") || "[]");
        sessionStorage.setItem("heard", JSON.stringify(heard.concat(event.detail)));
      });
    JS

    visit '/sample'
    find('#lvc-launcher').click
    send_from_panel 'First question'
    send_from_panel 'Second question'
    visit '/sample' # the panel opens itself again, which nobody did
    assert_selector '.lvc-msg.lvc-visitor', text: 'Second question'
    find('#lvc-close').click
    find('#custom-opener').click

    assert_equal [{ 'action' => 'open' }, { 'action' => 'message', 'first' => true },
                  { 'action' => 'message', 'first' => false }, { 'action' => 'open' }], heard
  ensure
    page.driver.browser.execute_cdp('Page.removeScriptToEvaluateOnNewDocument', **script) if script
  end

  test 'a greeter is named in the header and above the greeting' do
    Livechat.config.app_name = 'Acme'
    Livechat.config.greeter = 'Ada'
    visit '/sample'
    find('#lvc-launcher').click

    assert_selector '#lvc-header strong', exact_text: 'Ada from Acme'
    assert_selector '#lvc-list > .lvc-who:first-child', exact_text: 'Ada'
  end

  test 'the launcher shows an X while the chat is open, and closes it' do
    visit '/sample'
    launcher = find('#lvc-launcher')
    assert_equal ['Chat with us', true, false], launcher_says(launcher)

    launcher.click
    assert_selector '#lvc-panel'
    assert_equal ['Close', false, true], launcher_says(launcher)

    launcher.click
    assert_no_selector '#lvc-panel'
    assert_equal ['Chat with us', true, false], launcher_says(launcher)
  end

  test 'the launcher greeting opens the chat, says so to the page, and is then over' do
    Livechat.config.app_name = 'Acme'
    Livechat.config.greeter = 'Ada'
    Livechat.config.launcher_greeting = 'Hi! Do you have a question?'
    visit '/sample'
    execute_script('document.addEventListener("livechat", function (event) { window.heard = event.detail })')

    assert_selector '#lvc-launcher-greeting', text: "Ada from Acme\nHi! Do you have a question?"
    find('.lvc-greeting-open').click
    assert_selector '#lvc-panel'
    assert_no_selector '#lvc-launcher-greeting'
    assert_equal({ 'action' => 'open', 'from' => 'greeting' }, evaluate_script('window.heard'))

    find('#lvc-close').click
    assert_equal 'lvc-launcher', evaluate_script('document.activeElement.id')
    visit '/sample'
    assert_selector '#lvc-launcher'
    settle
    assert_no_selector '#lvc-launcher-greeting'
  end

  test 'a launcher greeting that was closed stays closed on the next page' do
    Livechat.config.launcher_greeting = 'Hi! Do you have a question?'
    visit '/sample'
    find('.lvc-greeting-close').click
    assert_no_selector '#lvc-launcher-greeting'
    assert_no_selector '#lvc-panel'

    visit '/sample'
    settle
    assert_no_selector '#lvc-launcher-greeting'
  end

  test 'neither a narrow screen nor someone with a conversation gets the launcher greeting' do
    Livechat.config.launcher_greeting = 'Hi! Do you have a question?'
    Livechat.config.attach_files = false
    visit '/sample'
    assert_selector '#lvc-launcher-greeting'
    on_a_narrow_screen { assert_no_selector '#lvc-launcher-greeting' }

    find('#lvc-launcher').click
    send_from_panel 'Hello?'
    find('#lvc-close').click
    execute_script('sessionStorage.clear()') # as in a new browser session
    visit '/sample'
    settle
    assert_no_selector '#lvc-launcher-greeting'
  end

  test 'times are in the language of the chat, not of the browser' do
    Livechat.config.attach_files = false
    visit '/livechat/chat?locale=fr'
    within '#lvc-panel' do
      find('#lvc-input').set('Bonjour')
      click_button 'Envoyer'
      assert_selector '.lvc-msg.lvc-visitor', text: 'Bonjour'
    end

    written = Livechat::Message.last.created_at.iso8601
    french = evaluate_script("new Date('#{written}').toLocaleString('fr', " \
                             "{ day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })")
    assert_selector '.lvc-who-visitor', text: french
  end

  test 'an opener that names its badge classes gets them in place of the built-in style' do
    Livechat.config.attach_files = false

    visit '/sample'
    find('#lvc-launcher').click
    within '#lvc-panel' do
      fill_in 'Write a message…', with: 'Is anyone there?'
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: 'Is anyone there?'
    end
    find('#lvc-close').click

    Livechat::Conversation.last.post_agent_message!(body: 'Yes, how can we help?', agent_id: '1', agent_label: 'Ada')
    visit '/sample'

    styled = find('#styled-opener .lvc-opener-badge.host-badge', text: '1')
    plain = find('#custom-opener .lvc-opener-badge', text: '1')
    assert_equal 'rgba(0, 0, 0, 0)', styled.evaluate_script('getComputedStyle(this).backgroundColor')
    assert_equal 'rgb(220, 38, 38)', plain.evaluate_script('getComputedStyle(this).backgroundColor')
  end

  test 'a message that fills the hidden field is not stored, and a person can send it again' do
    Livechat.config.attach_files = false

    visit '/sample'
    find('#lvc-launcher').click
    within '#lvc-panel' do
      trap = find('#lvc-form input[name=website]', visible: :all)
      assert_equal '-1', trap['tabindex']
      assert_equal 'true', trap.find(:xpath, '..', visible: :all)['aria-hidden']
      trap.execute_script("this.value = 'http://spam.example'")
      execute_script(<<~JS)
        document.addEventListener("livechat", function (event) {
          if (event.detail.action === "message") window.heardMessage = true;
        });
      JS

      fill_in 'Write a message…', with: 'Buy cheap pills'
      click_button 'Send'
      assert_selector '#lvc-error', text: I18n.t('livechat.error_send')
      assert_field 'Write a message…', with: 'Buy cheap pills'
    end

    assert_nil evaluate_script('window.heardMessage')
    assert_equal 0, Livechat::Conversation.count

    send_from_panel 'Buy cheap pills'
    assert_equal ['Buy cheap pills'], Livechat::Message.pluck(:body)
  end

  test 'a link to #livechat opens the panel, here or on arrival, and leaves no hash behind' do
    visit '/sample'
    find('#hash-opener').click
    assert_selector '#lvc-panel', visible: true
    assert_equal '', page.evaluate_script('window.location.hash')

    find('#lvc-close').click
    assert_no_selector '#lvc-panel', visible: true
    visit '/sample#livechat'
    assert_selector '#lvc-panel', visible: true
    assert_equal '', page.evaluate_script('window.location.hash')
  end

  test 'addresses in messages are links, and nothing else becomes markup' do
    Livechat.config.attach_files = false
    visit '/sample'
    find('#lvc-launcher').click
    within '#lvc-panel' do
      fill_in 'Write a message…', with: 'See <b>this</b> (https://example.com/a_(b)). Or mail me@example.com.'
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor a.lvc-link', count: 2
    end

    web, mail = all('.lvc-msg.lvc-visitor a.lvc-link')
    assert_equal ['https://example.com/a_(b)', 'https://example.com/a_(b)', '_blank'],
                 [web.text, web[:href], web[:target]]
    assert_includes web[:rel], 'noopener'
    assert_equal ['me@example.com', 'mailto:me@example.com'], [mail.text, mail[:href]]
    assert_selector '.lvc-msg.lvc-visitor', text: 'See <b>this</b> (https://example.com/a_(b)). Or mail me@example.com.'
    assert_no_selector '#lvc-panel b'
  end

  test 'the visitor sees "Seen" once an agent has read the message' do
    Livechat.config.attach_files = false
    Livechat.config.show_seen_to_visitors = true
    visit '/sample'
    find('#lvc-launcher').click
    within '#lvc-panel' do
      fill_in 'Write a message…', with: 'Hello?'
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: 'Hello?'
      assert_no_selector '.lvc-seen', visible: true
    end

    Livechat::Conversation.last.mark_read_for_agent!
    within('#lvc-panel') { assert_selector '.lvc-seen', text: 'Seen', visible: true, wait: 10 }

    Livechat::Conversation.last.post_agent_message!(body: 'Hi!', agent_id: '1', agent_label: 'Ada')
    within '#lvc-panel' do
      assert_selector '.lvc-msg.lvc-agent', exact_text: 'Hi!', wait: 10
      assert_no_selector '.lvc-seen', visible: true
    end
  end

  test 'a reply that lands just before the visitor sends is not skipped' do
    Livechat.config.attach_files = false
    visit '/sample'
    find('#lvc-launcher').click
    within '#lvc-panel' do
      fill_in 'Write a message…', with: 'First'
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: 'First'
    end

    conversation = Livechat::Conversation.last
    within '#lvc-panel' do
      fill_in 'Write a message…', with: 'Second'
      conversation.post_agent_message!(body: 'An answer in between', agent_id: '1', agent_label: 'Ada')
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: 'Second'
      assert_equal ['First', 'An answer in between', 'Second'], all('.lvc-msg').map(&:text).last(3)
    end
  end

  test 'follows the color scheme of the page over that of the system' do
    emulate_system_color_scheme('light')
    visit '/sample'
    find('#lvc-launcher').click
    assert_widget_scheme 'light'

    declare_page_color_scheme('dark')
    assert_widget_scheme 'dark'

    emulate_system_color_scheme('dark')
    declare_page_color_scheme('light')
    assert_widget_scheme 'light'
  ensure
    page.driver.browser.execute_cdp('Emulation.setEmulatedMedia', features: [])
  end

  test 'follows the system on a page that leaves the color scheme to it' do
    emulate_system_color_scheme('dark')
    visit '/sample'
    find('#lvc-launcher').click
    assert_widget_scheme 'dark'

    declare_page_color_scheme('light dark')
    assert_widget_scheme 'dark'

    emulate_system_color_scheme('light')
    assert_widget_scheme 'light'
  ensure
    page.driver.browser.execute_cdp('Emulation.setEmulatedMedia', features: [])
  end

  test 'guests kept to text get no file or record button, signed-in visitors get both' do
    Livechat.config.guest_attachments = false
    visit '/embedded'
    find('#lvc-launcher').click
    assert_selector '#lvc-send'
    assert_no_selector '#lvc-attach'
    assert_no_selector '#lvc-record'

    sign_in!
    visit '/sample' # the panel is still open from the last page
    assert_selector '#lvc-attach'
    assert_selector '#lvc-record'
  end

  test 'a page that forbids the microphone gets no record button' do
    visit '/sample?microphone=off'
    find('#lvc-launcher').click
    assert_selector '#lvc-attach'
    assert_no_selector '#lvc-record'
  end

  test 'send and save are dimmed until there is something to send or save' do
    visit '/sample'
    find('#lvc-launcher').click
    assert_selector '#lvc-send[aria-disabled=true]'

    find('#lvc-send').click
    assert_equal 'lvc-input', evaluate_script('document.activeElement.id')

    fill_in 'Write a message…', with: '   '
    assert_selector '#lvc-send[aria-disabled=true]'
    fill_in 'Write a message…', with: 'Hello'
    assert_selector '#lvc-send[aria-disabled=false]'

    click_button 'Send'
    assert_selector '.lvc-msg.lvc-visitor', text: 'Hello'
    assert_selector '#lvc-send[aria-disabled=true]'

    file = File.expand_path('../fixtures/files/notes.txt', __dir__)
    find('#lvc-form input[type=file]', visible: :all).attach_file(file)
    assert_selector '#lvc-send[aria-disabled=false]'
    find('.lvc-chip-x').click
    assert_selector '#lvc-send[aria-disabled=true]'

    assert_selector '#lvc-email button[aria-disabled=true]'
    find('#lvc-email input[type=email]').set('ann@example.com')
    assert_selector '#lvc-email button[aria-disabled=false]'
  end

  test 'a guest leaves an email with the first message, and only then' do
    Livechat.config.guest_email_required = true
    Livechat.config.attach_files = false
    visit '/sample'
    find('#lvc-launcher').click

    within '#lvc-panel' do
      # Enter with no address: nothing is sent, the text stays, the cursor moves on.
      find('#lvc-input').send_keys('What does it cost?', :enter)
      assert_selector '#lvc-error', text: I18n.t('livechat.email_required')
      assert_equal 'lvc-guest-email-input', evaluate_script('document.activeElement.id')
      assert_equal 'What does it cost?', find('#lvc-input').value

      fill_in I18n.t('livechat.email_label'), with: 'ann@gmail'
      assert_no_selector '#lvc-error'
      click_button 'Send'
      assert_selector '#lvc-error'
      assert_equal 0, Livechat::Conversation.count

      fill_in I18n.t('livechat.email_label'), with: 'ann@gmail.com'
      find_field(I18n.t('livechat.email_label')).send_keys(:enter)
      assert_selector '.lvc-msg.lvc-visitor', text: 'What does it cost?'
      assert_selector '.lvc-msg + .lvc-system', text: 'ann@gmail.com'
      assert_no_selector '#lvc-guest-email'
      assert_no_selector '#lvc-email'
    end
    assert_equal 'ann@gmail.com', Livechat::Conversation.last.visitor_email

    visit '/sample' # the panel is still open from the last page
    send_from_panel 'And for 300 people?'
    assert_no_selector '#lvc-guest-email'
  end

  test 'a page opened before the email was required shows the field when the server refuses' do
    Livechat.config.attach_files = false
    visit '/sample'
    find('#lvc-launcher').click
    assert_no_selector '#lvc-guest-email'
    Livechat.config.guest_email_required = true

    within '#lvc-panel' do
      fill_in 'Write a message…', with: 'Hello?'
      click_button 'Send'
      fill_in I18n.t('livechat.email_label'), with: 'ann@example.com'
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: 'Hello?'
    end
  end

  test 'a prefilled message keeps its full height when the email field appears' do
    Livechat.config.guest_email_required = true
    visit '/sample'
    execute_script("window.Livechat.open('one two three '.repeat(12))")
    assert_selector '#lvc-guest-email'
    assert evaluate_script('(function (e) { return e.clientHeight >= Math.min(e.scrollHeight, 110) })' \
                           "(document.querySelector('#lvc-input'))")
  end

  test 'signed-in visitors are not asked for an email' do
    Livechat.config.guest_email_required = true
    sign_in!
    visit '/sample'
    find('#lvc-launcher').click
    send_from_panel 'Hello'
    assert_no_selector '#lvc-guest-email'
  end

  private

  def send_from_panel(text)
    within '#lvc-panel' do
      fill_in 'Write a message…', with: text
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: text
    end
  end

  # What the launcher is called, and which of its two icons can be seen.
  def launcher_says(launcher)
    [launcher['aria-label'], *%w[chat close].map { |icon| launcher.has_css?(".lvc-icon-#{icon}", wait: 0) }]
  end

  def settle
    page.evaluate_async_script('setTimeout(arguments[0], 500)')
  end

  def on_a_narrow_screen
    page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride',
                                    width: 390, height: 844, deviceScaleFactor: 1, mobile: false)
    yield
  ensure
    page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
  end

  def heard = JSON.parse(evaluate_script('sessionStorage.getItem("heard")') || '[]')

  def emulate_system_color_scheme(scheme)
    page.driver.browser.execute_cdp('Emulation.setEmulatedMedia',
                                    features: [{ name: 'prefers-color-scheme', value: scheme }])
  end

  def declare_page_color_scheme(scheme)
    execute_script('document.documentElement.style.colorScheme = arguments[0]', scheme)
  end

  def assert_widget_scheme(scheme)
    surface = { 'light' => '255, 255, 255', 'dark' => '26, 31, 38' }.fetch(scheme)
    assert_selector '#lvc-panel', style: { 'background-color' => /\(#{surface}\b/ }
  end
end
