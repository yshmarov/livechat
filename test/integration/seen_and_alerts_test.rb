# frozen_string_literal: true

require 'test_helper'

# "Seen" marks on both sides, and what the inbox's tab title and desktop
# alerts read from the token poll.
class SeenAndAlertsTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper

  test 'the visitor sees "Seen" once an agent opened the thread' do
    Livechat.config.show_seen_to_visitors = true
    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json
    post '/livechat/widget/messages', params: { body: 'anyone?' }, as: :json
    conversation = Livechat::Conversation.last

    get '/livechat/widget/conversation'
    assert_nil response.parsed_body['seen_through'], 'nobody has read it yet'

    as_agent!
    get "/livechat/inbox/conversations/#{conversation.id}"

    get '/livechat/widget/conversation'
    assert_equal conversation.messages.from_visitor.chronological.last.id, response.parsed_body['seen_through']
  end

  test 'visitors do not see the mark by default' do
    Livechat.config.show_seen_to_visitors = Livechat::Configuration.new.show_seen_to_visitors
    assert_equal false, Livechat.config.show_seen_to_visitors
    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json
    Livechat::Conversation.last.mark_read_for_agent!

    get '/livechat/widget/conversation'
    assert_nil response.parsed_body['seen_through']
  end

  test 'the agent sees "Seen" once the visitor read the reply' do
    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json
    conversation = Livechat::Conversation.last
    reply = conversation.post_agent_message!(body: 'Hi!', agent_id: '1', agent_label: 'Ada')

    as_agent!
    get "/livechat/inbox/conversations/#{conversation.id}"
    assert_nil response.parsed_body['seen_through']

    post '/livechat/widget/read'
    get "/livechat/inbox/conversations/#{conversation.id}"
    assert_equal reply.id, response.parsed_body['seen_through']
    get "/livechat/inbox/conversations/#{conversation.id}/messages", params: { after: reply.id }
    assert_equal reply.id, response.parsed_body['seen_through']
  end

  test 'a read nudges the conversation stream only when it changed something' do
    Livechat.config.action_cable = true
    conversation = start_conversation
    conversation.post_visitor_message!('hello')
    stream = "livechat:conversation:#{conversation.id}"

    assert_broadcasts(stream, 1) { assert_equal 1, conversation.mark_read_for_agent! }
    assert_no_broadcasts(stream) { assert_equal 0, conversation.mark_read_for_agent! }
    assert_no_broadcasts(stream) { conversation.mark_read_for_visitor! }
  end

  test 'the token carries the unread count and the newest unread message' do
    grace = start_conversation(token: 'g', visitor_label: 'Grace')
    grace.post_visitor_message!('first')
    newest = grace.post_visitor_message!('second')
    start_conversation(token: 'h').post_visitor_message!('older thread').tap do |message|
      message.conversation.mark_read_for_agent!
    end

    as_agent!
    get '/livechat/inbox/token'
    body = response.parsed_body
    assert_equal 2, body['unread']
    assert_equal({ 'conversation_id' => grace.id, 'message_id' => newest.id,
                   'name' => 'Grace', 'preview' => 'second' }, body['latest'].except('at'))
    assert_equal Livechat::Message.find(body['latest']['message_id']).created_at, Time.iso8601(body['latest']['at'])

    get "/livechat/inbox/conversations/#{grace.id}"
    get '/livechat/inbox/token'
    assert_equal 0, response.parsed_body['unread']
    assert_nil response.parsed_body['latest']
  end

  test 'the token counts only the request tenant' do
    Livechat.config.tenant = ->(request) { request.host.split('.').first.presence }
    Livechat::Conversation.for_tenant('a').create!(visitor_token: 't1').post_visitor_message!('from A')
    Livechat::Conversation.for_tenant('b').create!(visitor_token: 't2').post_visitor_message!('from B')

    as_agent!
    host! 'a.example.com'
    get '/livechat/inbox/token'
    assert_equal 1, response.parsed_body['unread']
    assert_equal 'from A', response.parsed_body['latest']['preview']
  end

  test 'the inbox pages carry the labels for seen marks and alerts' do
    as_agent!
    get '/livechat/'
    strings = inbox_config['strings']
    assert_equal 'Seen', strings['seen']
    assert_equal 'Desktop notifications', strings['notify']
    assert_equal 'New message from %{name}', strings['new_message_from']
  end
end
