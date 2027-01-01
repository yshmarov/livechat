# frozen_string_literal: true

require 'test_helper'

class AgentFirstMessageTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  setup do
    @grace = fake_user(id: 7, name: 'Grace Hopper', email: 'grace@example.com')
    grace = @grace
    Livechat.config.find_visitor = ->(id) { grace if id == '7' }
  end

  test 'only agents can write first' do
    get '/livechat/new?visitor_id=7'
    assert_response :forbidden

    post '/livechat/inbox/conversations', params: { visitor_id: 7, body: 'hello' }
    assert_response :forbidden
    assert_equal 0, Livechat::Conversation.count
  end

  test 'without find_visitor the page says which setting to add' do
    Livechat.config.find_visitor = nil
    as_agent!

    get '/livechat/new?visitor_id=7'
    assert_response :not_found
    assert_includes response.body, 'find_visitor'

    post '/livechat/inbox/conversations', params: { visitor_id: 7, body: 'hello' }
    assert_response :not_found
    assert_equal 0, Livechat::Conversation.count
  end

  test 'an id find_visitor does not recognise is a 404' do
    as_agent!

    get '/livechat/new?visitor_id=8'
    assert_response :not_found
  end

  test 'the page offers a composer for someone without a thread' do
    as_agent!

    get '/livechat/new?visitor_id=7'

    assert_response :ok
    config = inbox_config
    assert_equal 'new', config['mode']
    assert_equal({ 'id' => '7', 'label' => 'Grace Hopper', 'email' => 'grace@example.com' },
                 config['visitor'].except('hint'))
    assert_includes config['visitor']['hint'], I18n.t('livechat.dashboard.first_message_hint')
    refute_includes config['visitor']['hint'], 'also get it by email'

    Livechat.config.mailer_from = 'chat@example.com'
    get '/livechat/new?visitor_id=7'
    assert_includes inbox_config['visitor']['hint'], 'also get it by email at grace@example.com'
  end

  test 'someone who already has a thread is sent to it' do
    existing = Livechat::Conversation.create!(visitor_id: '7')
    as_agent!

    get '/livechat/new?visitor_id=7'

    assert_redirected_to "/livechat/#{existing.id}"
  end

  test 'the first message starts a thread the visitor sees in the widget' do
    as_agent!

    post '/livechat/inbox/conversations', params: { visitor_id: 7, body: 'Your invoice is ready' }

    conversation = Livechat::Conversation.sole
    message = conversation.messages.sole
    assert_response :created
    assert_equal [conversation.id, message.id],
                 [response.parsed_body['conversation']['id'], response.parsed_body['message']['id']]
    assert_equal '7', conversation.visitor_id
    assert_equal 'Grace Hopper', conversation.visitor_label
    assert_equal 'grace@example.com', conversation.visitor_email
    assert message.agent?
    assert_equal 'Ada Lovelace', message.agent_label

    sign_in!(user: @grace)
    get '/livechat/widget/conversation'
    body = response.parsed_body
    assert_equal 1, body['unread']
    assert_equal ['Your invoice is ready'], body['messages'].pluck('body')
  end

  test 'writing to someone who has a thread adds to it' do
    existing = Livechat::Conversation.create!(visitor_id: '7')
    as_agent!

    post '/livechat/inbox/conversations', params: { visitor_id: 7, body: 'Following up' }

    assert_equal [existing], Livechat::Conversation.all.to_a
    assert_equal ['Following up'], existing.messages.pluck(:body)
  end

  test 'a rejected first message leaves no empty thread behind' do
    Livechat.config.attach_files = false
    as_agent!

    post '/livechat/inbox/conversations', params: { visitor_id: 7, body: '  ' }

    assert_response :unprocessable_entity
    assert_equal 0, Livechat::Conversation.count
  end

  test 'the email says they were written to, not replied to' do
    Livechat.config.mailer_from = 'chat@example.com'
    as_agent!

    post '/livechat/inbox/conversations', params: { visitor_id: 7, body: 'Your invoice is ready' }
    perform_enqueued_jobs

    mail = ActionMailer::Base.deliveries.sole
    assert_equal ['grace@example.com'], mail.to
    assert_includes mail.subject, 'Ada Lovelace sent you a message on'
    assert_includes mail.body.to_s, 'Unread messages from Ada Lovelace:'
    assert_includes mail.body.to_s, 'http://dummy.example.com/livechat/chat'
  end

  test 'a reply after the visitor wrote keeps the reply wording' do
    Livechat.config.mailer_from = 'chat@example.com'
    conversation = Livechat::Conversation.create!(visitor_id: '7', visitor_email: 'grace@example.com')
    conversation.post_visitor_message!('hello')

    Livechat::Notifications.agent_message(
      conversation.post_agent_message!(body: 'hi!', agent_id: 1, agent_label: 'Ada')
    )
    perform_enqueued_jobs

    assert_includes ActionMailer::Base.deliveries.sole.subject, 'Ada replied to you on'
  end

  test 'hosts link to the page with new_conversation_path' do
    assert_equal '/livechat/new?visitor_id=7', Livechat.new_conversation_path(@grace)
    assert_equal '/livechat/new?visitor_id=abc-1', Livechat.new_conversation_path('abc-1')
  end
end
