# frozen_string_literal: true

require 'test_helper'

class InboxSystemTest < ApplicationSystemTestCase
  setup do
    Livechat.config.authorize_agent = ->(_request) { true }
    Livechat.config.attach_files = false
    @forgery_protection = ActionController::Base.allow_forgery_protection
    @per_form_tokens = ActionController::Base.per_form_csrf_tokens
    @remote_forms = ActionView::Helpers::FormHelper.form_with_generates_remote_forms
    @embedded_tokens = ActionView::Helpers::FormTagHelper.embed_authenticity_token_in_remote_forms
    ActionController::Base.allow_forgery_protection = true
    ActionController::Base.per_form_csrf_tokens = true
    @conversation = start_conversation(visitor_label: 'Grace')
    @conversation.post_visitor_message!('Can you help with my account?')
  end

  teardown do
    ActionController::Base.allow_forgery_protection = @forgery_protection
    ActionController::Base.per_form_csrf_tokens = @per_form_tokens
    ActionView::Helpers::FormHelper.form_with_generates_remote_forms = @remote_forms
    ActionView::Helpers::FormTagHelper.embed_authenticity_token_in_remote_forms = @embedded_tokens
  end

  test 'resolve and reopen use valid per-form CSRF tokens on both inbox views' do
    ["/livechat/#{@conversation.id}", "/livechat?conversation_id=#{@conversation.id}"].each do |path|
      visit path
      within '.status-switch' do
        click_button 'Resolved'
      end
      assert_selector '.status-resolved.current'
      assert @conversation.reload.resolved?
      within '.status-switch' do
        click_button 'Open'
      end
      assert_selector '.status-open.current'
      assert @conversation.reload.open?
    end
  end

  test 'picking a site narrows the list at once' do
    @conversation.update_columns(page_url: 'https://pricing-site.test/plans')
    start_conversation(token: 'other', visitor_label: 'Ada').post_visitor_message!('from somewhere else')
    Livechat.config.allowed_embed_origins = ['https://pricing-site.test']

    visit '/livechat'
    assert_selector '.record-name', count: 2
    select 'pricing-site.test', from: 'site'

    assert_current_path(/site=pricing-site\.test/)
    assert_selector '.record-name', count: 1, text: 'Grace'
  end

  test 'status changes and replies work with legacy remote form defaults without Rails UJS' do
    ActionView::Helpers::FormHelper.form_with_generates_remote_forms = true
    ActionView::Helpers::FormTagHelper.embed_authenticity_token_in_remote_forms = false
    visit "/livechat?conversation_id=#{@conversation.id}"
    within '.status-switch' do
      click_button 'Resolved'
    end
    assert_selector '.status-resolved.current'
    within '.status-switch' do
      click_button 'Open'
    end
    assert_selector '.status-open.current'
    fill_in 'Write your reply…', with: 'A reply from the legacy host'
    within 'form.reply' do
      click_button 'Send'
    end
    assert_selector '.msg.agent', text: 'A reply from the legacy host'
  end

  test 'keyboard replies return focus to the split-pane composer without focusing it on entry' do
    visit "/livechat?conversation_id=#{@conversation.id}"
    assert_no_selector '.reply textarea:focus'
    fill_in 'Write your reply…', with: 'First keyboard reply'
    find('.reply textarea').send_keys(%i[control enter])
    assert_selector '.msg.agent', text: 'First keyboard reply'
    assert_selector '.reply textarea:focus'
    assert_equal '', find('.reply textarea').value

    find('.reply textarea:focus').send_keys('Second keyboard reply', %i[meta enter])
    assert_selector '.msg.agent', text: 'Second keyboard reply'
    assert_selector '.reply textarea:focus'
    assert_equal 2, @conversation.messages.from_agent.count
  end

  test 'keyboard replies retain focus on the standalone thread' do
    visit "/livechat/#{@conversation.id}"
    fill_in 'Write your reply…', with: 'Standalone keyboard reply'
    find('.reply textarea').send_keys(%i[control enter])
    assert_selector '.msg.agent', text: 'Standalone keyboard reply'
    assert_selector '.reply textarea:focus'
  end

  test 'visitor data is shown as text, never as markup' do
    hostile = '<img src=x onerror="window.pwned=1">'
    start_conversation(token: 'hostile', visitor_label: hostile).post_visitor_message!("<b>#{hostile}</b>")

    visit '/livechat'
    assert_selector '.record-name', text: hostile
    find('.record-name', text: hostile).click

    assert_selector '.msg.visitor', text: "<b>#{hostile}</b>"
    assert_no_selector '.lvc-dashboard img'
    assert_no_selector '.thread b'
    assert_nil page.evaluate_script('window.pwned')
  end

  test 'opening a thread from the list stays on the page, and Back closes it' do
    visit '/livechat'
    page.execute_script('window.sameDocument = true')
    find('.record-name', text: 'Grace').click

    assert_selector '.dashboard-shell.has-selected'
    assert_selector '.msg.visitor', text: 'Can you help with my account?'
    assert_selector '.record-row.active .record-name', text: 'Grace'
    assert_current_path(/conversation_id=#{@conversation.id}/)
    assert page.evaluate_script('window.sameDocument'), 'the page reloaded'

    page.go_back
    assert_selector '.empty-state'
    assert_no_selector '.dashboard-shell.has-selected'
  end

  test 'search and tabs filter the list in place' do
    start_conversation(token: 'billing', visitor_label: 'Ada').post_visitor_message!('my invoice is wrong')
    resolved = start_conversation(token: 'done', visitor_label: 'Alan')
    resolved.post_visitor_message!('thanks')
    resolved.resolve_by!('Ada')

    visit '/livechat'
    assert_selector '.record-name', count: 2
    fill_in 'Search', with: 'invoice'
    click_button 'Search'
    assert_current_path(/q=invoice/)
    assert_selector '.record-name', count: 1, text: 'Ada'

    fill_in 'Search', with: ''
    click_button 'Search'
    find('.tabs a', text: 'Resolved').click
    assert_selector '.tabs a.active', text: 'Resolved'
    assert_selector '.record-name', count: 1, text: 'Alan'
  end

  test 'the list and an open thread update while the agent watches' do
    visit "/livechat?conversation_id=#{@conversation.id}"
    assert_selector '.msg.visitor', count: 1

    start_conversation(token: 'late', visitor_label: 'Late Lucy').post_visitor_message!('just arrived')
    @conversation.post_visitor_message!('Still there?')

    using_wait_time(12) do
      assert_selector '.record-name', text: 'Late Lucy'
      assert_selector '.msg.visitor', text: 'Still there?'
    end
  end

  test 'an agent writes first and lands in the new thread' do
    grace = Struct.new(:id, :name, :email).new(7, 'Grace Hopper', 'grace@example.com')
    Livechat.config.find_visitor = ->(id) { grace if id == '7' }

    visit '/livechat/new?visitor_id=7'
    assert_selector 'h1', text: 'Grace Hopper'
    fill_in 'Write your message…', with: 'Your invoice is ready'
    within('form.reply') { click_button 'Send' }

    assert_selector '.msg.agent', text: 'Your invoice is ready'
    conversation = Livechat::Conversation.find_by!(visitor_id: '7')
    assert_current_path "/livechat/#{conversation.id}"
  end

  test 'a rejected reply keeps the draft and says why' do
    visit "/livechat/#{@conversation.id}"
    too_long = 'x' * (Livechat::Message::MAX_BODY_LENGTH + 1)
    find('.reply textarea').set(too_long)
    within('form.reply') { click_button 'Send' }

    assert_selector '.flash.alert', text: /too long/i
    assert_equal too_long, find('.reply textarea').value
    assert_equal 0, @conversation.messages.from_agent.count
  end

  test 'a reply can carry a file' do
    Livechat.config.attach_files = true
    visit "/livechat/#{@conversation.id}"

    find('input.reply-file', visible: :all).attach_file(file_fixture('pixel.png'), make_visible: true)
    assert_selector '.chips .chip-name', text: 'pixel.png'
    within('form.reply') { click_button 'Send' }

    assert_selector '.msg.agent .att-img img[alt="pixel.png"]'
    assert_no_selector '.chips .chip'
    assert_equal 1, @conversation.messages.from_agent.sole.files.count
  end

  test 'a visitor message that lands just before a reply is not skipped' do
    visit "/livechat/#{@conversation.id}"
    assert_selector '.msg.visitor', count: 1
    fill_in 'Write your reply…', with: 'Here is the answer'
    @conversation.post_visitor_message!('Sorry, one more detail') # before the next poll
    find('.reply textarea').send_keys(%i[control enter])

    assert_selector '.msg.agent', text: 'Here is the answer'
    assert_selector '.msg.visitor', text: 'Sorry, one more detail'
    assert_equal ['Can you help with my account?', 'Sorry, one more detail', 'Here is the answer'],
                 all('.thread .msg').map(&:text)
  end

  test 'a link to a thread that is gone shows the list' do
    visit '/livechat?conversation_id=999999'

    assert_selector '.empty-state'
    assert_no_selector '.dashboard-shell.has-selected'
    assert_no_current_path(/conversation_id/)
    assert_selector '.record-name', text: 'Grace'
  end

  test 'a stale CSRF token reloads the page once, and the next try works' do
    visit "/livechat/#{@conversation.id}"
    assert_selector '.status-switch .status-open.current'
    page.execute_script('window.sameDocument = true')
    page.driver.browser.manage.delete_all_cookies # the session, and with it the token, is gone

    within('.status-switch') { click_button 'Resolved' }
    assert_no_selector '.status-switch button[disabled]'
    assert_nil page.evaluate_script('window.sameDocument'), 'the page did not reload'
    assert @conversation.reload.open?

    within('.status-switch') { click_button 'Resolved' }
    assert_selector '.status-switch .status-resolved.current'
    assert @conversation.reload.resolved?
  end

  test 'addresses in messages are links' do
    @conversation.post_visitor_message!('Docs at www.example.com/help, or <i>write</i> to help@example.com')

    visit "/livechat/#{@conversation.id}"
    assert_selector '.msg.visitor a.msg-link', count: 2
    web, mail = all('.msg.visitor a.msg-link')
    assert_equal ['www.example.com/help', 'https://www.example.com/help', '_blank'],
                 [web.text, web[:href], web[:target]]
    assert_equal 'mailto:help@example.com', mail[:href]
    assert_no_selector '.thread i'
  end

  test 'the agent sees "Seen" once the visitor read the reply' do
    visit "/livechat/#{@conversation.id}"
    fill_in 'Write your reply…', with: 'Happy to help'
    find('.reply textarea').send_keys(%i[control enter])
    assert_selector '.msg.agent', text: 'Happy to help'
    assert_no_selector '.thread .seen', visible: true

    @conversation.mark_read_for_visitor!
    assert_selector '.thread .seen', text: 'Seen', visible: true, wait: 12
  end

  test 'the tab title counts unread messages, and a new one raises a desktop notification' do
    # A stand-in for the browser's Notification API, already allowed, and a
    # window that is not in front: headless Chrome has no notification UI.
    fake = page.driver.browser.execute_cdp('Page.addScriptToEvaluateOnNewDocument', source: <<~JS)
      window.__notifications = [];
      window.Notification = function (title, options) { window.__notifications.push([title, options.body]); };
      window.Notification.permission = "default";
      window.Notification.requestPermission = function () {
        window.Notification.permission = "granted";
        return Promise.resolve("granted");
      };
      document.hasFocus = function () { return false; };
    JS

    visit '/livechat'
    assert_selector '.record-row', count: 1
    assert_match(/\A\(1\) /, page.title)
    find('.notify-toggle input').check
    assert_equal '1', page.evaluate_script('localStorage.getItem("livechat:inbox-notify")')

    @conversation.post_visitor_message!('Are you still there?')
    using_wait_time(12) do
      assert_selector '.record-copy', text: 'Are you still there?'
      assert_equal [['New message from Grace', 'Are you still there?']],
                   page.evaluate_script('window.__notifications')
    end
    assert_match(/\A\(2\) /, page.title)

    visit "/livechat?conversation_id=#{@conversation.id}"
    assert_selector '.msg.visitor', text: 'Are you still there?'
    assert_no_match(/\A\(\d+\) /, page.title)
  ensure
    page.driver.browser.execute_cdp('Page.removeScriptToEvaluateOnNewDocument', identifier: fake['identifier']) if fake
  end

  test 'the inbox stops polling and retitling once the host swaps the page out' do
    visit '/livechat'
    assert_match(/\A\(1\) /, page.title)

    # What a Turbo Drive visit does: a new body and title, the script still loaded.
    page.execute_script("document.getElementById('lvc-inbox').remove(); document.title = 'Elsewhere'")
    sleep 6 # past one poll
    assert_equal 'Elsewhere', page.title
  end

  # Turbo Drive restores a page from its cache already drawn, then runs the
  # body's scripts again.
  test 'running again on a page that is already drawn does not double it' do
    visit '/livechat'
    assert_selector '.record-row', count: 1

    assert page.evaluate_async_script(<<~JS)
      var done = arguments[0];
      var script = document.createElement('script');
      var src = document.querySelector('script[src*="dashboard.js"]').src;
      // The test app enforces Trusted Types, which take a script URL only from a policy.
      script.src = trustedTypes.createPolicy('test', { createScriptURL: function (url) { return url; } }).createScriptURL(src);
      script.onload = function () { done(true); };
      document.body.appendChild(script);
    JS

    assert_selector '.dashboard-shell', count: 1
    assert_selector '.record-row', count: 1
    assert_selector '.notify-toggle', maximum: 1
  end
end
