# frozen_string_literal: true

require 'test_helper'

class NotificationsTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  test 'on_visitor_message hook fires with the saved message' do
    seen = []
    Livechat.config.on_visitor_message = ->(message) { seen << message }

    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json

    assert_equal 1, seen.size
    assert_equal 'hello', seen.first.body
  end

  test "the hook and the team's email keep the app's locale when the visitor's differs" do
    hook_locale = nil
    Livechat.config.on_visitor_message = ->(_message) { hook_locale = I18n.locale }
    Livechat.config.mailer_from = 'chat@example.com'
    Livechat.config.agent_emails = ['team@example.com']

    perform_enqueued_jobs do
      post '/livechat/widget/messages', params: { body: 'bonjour', locale: 'fr' }, as: :json
    end

    assert_equal :en, hook_locale
    assert_match(/wrote to you on/, ActionMailer::Base.deliveries.last.subject)
  end

  test 'a failing hook never breaks the chat' do
    Livechat.config.on_visitor_message = ->(_message) { raise 'boom' }

    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json
    assert_response :created
  end

  test 'agents are emailed once per unread stretch' do
    Livechat.config.mailer_from = 'chat@example.com'
    Livechat.config.agent_emails = ['team@example.com']

    assert_enqueued_emails 1 do
      post '/livechat/widget/messages', params: { body: 'first' }, as: :json
      post '/livechat/widget/messages', params: { body: 'second' }, as: :json
    end

    # Once an agent reads the thread, the next message starts a new stretch.
    Livechat::Conversation.last.mark_read_for_agent!
    assert_enqueued_emails 1 do
      post '/livechat/widget/messages', params: { body: 'third' }, as: :json
    end
  end

  test 'no email without mailer_from or agent_emails' do
    Livechat.config.agent_emails = ['team@example.com'] # but no mailer_from
    assert_no_enqueued_emails do
      post '/livechat/widget/messages', params: { body: 'hello' }, as: :json
    end
  end

  test 'visitor mail content and recipients' do
    Livechat.config.mailer_from = 'chat@example.com'
    Livechat.config.agent_emails = -> { %w[a@example.com b@example.com] }

    post '/livechat/widget/messages',
         params: { body: 'help me', page_url: 'http://dummy.example.com/checkout', locale: 'en' },
         as: :json
    post '/livechat/widget/messages', params: { body: 'payment fails' }, as: :json

    assert_enqueued_emails 1
    perform_enqueued_jobs
    mail = ActionMailer::Base.deliveries.last
    assert_equal %w[a@example.com b@example.com], mail.to
    assert_includes mail.body.to_s, '2 unread messages'
    assert_includes mail.body.to_s, 'help me'
    assert_includes mail.body.to_s, 'payment fails'
    assert_includes mail.body.to_s, 'Page: http://dummy.example.com/checkout'
    assert_includes mail.body.to_s, 'Locale: en'
    assert_includes mail.body.to_s, 'http://dummy.example.com/livechat/'
  end

  test 'visitors with an email are notified of the first unread reply only' do
    Livechat.config.mailer_from = 'chat@example.com'

    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json
    conversation = Livechat::Conversation.last
    conversation.update!(visitor_email: 'guest@example.com')

    assert_enqueued_emails 1 do
      Livechat::Notifications.agent_message(
        conversation.post_agent_message!(body: 'hi!', agent_id: 1, agent_label: 'Ada')
      )
      Livechat::Notifications.agent_message(
        conversation.post_agent_message!(body: 'still there?', agent_id: 1, agent_label: 'Ada')
      )
    end

    perform_enqueued_jobs
    mail = ActionMailer::Base.deliveries.last
    assert_equal ['guest@example.com'], mail.to
    assert_includes mail.body.to_s, 'Unread messages from Ada:'
    assert_includes mail.body.to_s, 'hi!'
    assert_includes mail.body.to_s, 'still there?'
  end

  test 'reply_by! sends a reply the way the inbox does, from outside it' do
    Livechat.config.mailer_from = 'chat@example.com'
    conversation = start_conversation(visitor_email: 'guest@example.com')
    conversation.post_visitor_message!('hello')

    message = nil
    assert_enqueued_emails(1) { message = conversation.reply_by!(fake_user, body: 'hi!') }

    assert_equal ['42', 'Ada Lovelace'], [message.agent_id, message.agent_label]
    assert_equal 0, conversation.unread_from_visitor_count
  end

  test 'reply_by! with no agent replies as Support' do
    message = start_conversation.reply_by!(nil, body: 'hi!')

    assert_equal %w[0 Support], [message.agent_id, message.agent_label]
  end

  test 'the reply email is plain text unless the host names a mail layout' do
    mail = reply_mail('see https://elsewhere.example <b>now</b>')

    assert_equal 'text/plain', mail.mime_type
  end

  test 'with a mail layout the reply email gains an HTML part inside it' do
    Livechat.config.mailer_layout = 'mailer'
    mail = reply_mail('see https://elsewhere.example <b>now</b>')
    html = Nokogiri::HTML(mail.html_part.decoded)

    assert_equal 'multipart/alternative', mail.mime_type
    assert_includes mail.text_part.decoded, 'see https://elsewhere.example <b>now</b>'
    assert html.at_css('body[data-host-mail-layout]')
    assert_includes html.text, 'see https://elsewhere.example <b>now</b>'
    assert_empty html.css('b')
    assert_equal(['http://dummy.example.com/livechat/chat?locale=en'], html.css('a').map { |link| link['href'] })
  end

  test "the reply email is in the visitor's language, whatever the agent's is" do
    Livechat.config.mailer_layout = 'mailer'
    mail = reply_mail('Bonjour', locale: 'fr')

    assert_match(/Ada vous a répondu sur|Ada vous a envoyé un message/, mail.subject)
    [mail.text_part, mail.html_part].each do |part|
      assert_includes part.decoded, 'Messages non lus de Ada'
      assert_includes part.decoded, 'Poursuivre la conversation'
    end
    assert_equal :en, I18n.locale
  end

  test "the reply email falls back to the agent's language when the visitor's is unknown" do
    I18n.with_locale(:fr) do
      [nil, 'klingon'].each do |locale|
        assert_includes reply_mail('Bonjour', locale:).body.decoded, 'Messages non lus de Ada'
      end
    end
  end

  test 'the reply email counts what it leaves out and names files without text' do
    Livechat.config.mailer_from = 'chat@example.com'
    conversation = start_conversation(visitor_email: 'guest@example.com')
    conversation.post_agent_message!(body: nil, agent_id: 1, agent_label: 'Ada',
                                     files: [fixture_file_upload('pixel.png', 'image/png')])
    6.times { |n| conversation.post_agent_message!(body: "part #{n}", agent_id: 1, agent_label: 'Ada') }

    mail = Livechat::Mailer.new_agent_reply(conversation.messages.chronological.first).body.decoded
    assert_includes mail, 'Files: pixel.png'
    assert_includes mail, 'More unread messages: 2'
  end

  private

  def reply_mail(body, locale: 'en')
    Livechat.config.mailer_from = 'chat@example.com'
    conversation = Livechat::Conversation.create!(visitor_token: SecureRandom.hex(8), locale:,
                                                  visitor_email: 'guest@example.com',
                                                  page_url: 'http://dummy.example.com/pricing')
    Livechat::Mailer.new_agent_reply(conversation.post_agent_message!(body: body, agent_id: 1, agent_label: 'Ada'))
  end
end
