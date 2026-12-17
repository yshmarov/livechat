# frozen_string_literal: true

require 'test_helper'

# The inbox's JSON API. Every assertion is on status codes and JSON shapes
# only, never on Ruby objects' internals beyond the database rows, so these
# can become language-neutral conformance tests for ports of the server.
class InboxApiTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  test 'every endpoint is forbidden until authorize_agent says otherwise' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello')

    get '/livechat/inbox/conversations'
    assert_response :forbidden
    get '/livechat/inbox/token'
    assert_response :forbidden
    get "/livechat/inbox/conversations/#{conversation.id}"
    assert_response :forbidden
    post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { body: 'sneaky' }
    assert_response :forbidden
    post "/livechat/inbox/conversations/#{conversation.id}/resolve"
    assert_response :forbidden

    assert_equal 1, conversation.messages.count
    assert conversation.reload.open?
  end

  test 'the list carries counts, unread badges, agents and paging' do
    grace = start_conversation(token: 'a', visitor_label: 'Grace', visitor_email: 'grace@example.com',
                               locale: 'de')
    grace.post_visitor_message!('anyone there?')
    grace.post_agent_message!(body: 'Yes', agent_id: '1', agent_label: 'Ada')
    grace.post_visitor_message!('great')
    start_conversation(token: 'b').resolve_by!('Ada')

    as_agent!
    get '/livechat/inbox/conversations'

    assert_response :ok
    body = response.parsed_body
    assert_equal 'open', body['status']
    assert_equal({ 'open' => 1, 'resolved' => 1 }, body['counts'])
    assert_equal 0, body['offset']
    assert_equal 50, body['per_page']
    assert_equal false, body['more']
    assert_equal [], body['sites']
    assert_nil body['cable']
    assert_match(/\A[\d.]+-\d+-\d+\z/, body['token'])

    row = body['conversations'].sole
    assert_equal grace.id, row['id']
    assert_equal 'open', row['status']
    assert_equal 'Grace', row['name']
    assert_equal 'grace@example.com', row['email']
    assert_equal 'de', row['locale']
    assert_equal 'great', row['preview']
    assert_equal 2, row['unread'], 'post_agent_message! alone reads nothing; reply_by! does'
    assert_equal ['Ada'], row['agents']
    assert_nil row['site']
    assert_equal grace.reload.last_activity_at.iso8601, row['last_activity_at']
  end

  test 'the list filters by status and search, and pages' do
    resolved = start_conversation(token: 'r', visitor_label: 'Resolved Rita')
    resolved.post_visitor_message!('done')
    resolved.resolve_by!('Ada')
    52.times do |i|
      start_conversation(token: "t#{i}", visitor_label: "Visitor #{i}").post_visitor_message!("note #{i}")
    end
    start_conversation(token: 'needle', visitor_label: 'Nobody').post_visitor_message!('a Haystack question')

    as_agent!
    get '/livechat/inbox/conversations', params: { status: 'resolved' }
    assert_equal ['Resolved Rita'], response.parsed_body['conversations'].pluck('name')

    get '/livechat/inbox/conversations', params: { q: 'haystack' }
    assert_equal ['Nobody'], response.parsed_body['conversations'].pluck('name')

    get '/livechat/inbox/conversations'
    first_page = response.parsed_body
    assert_equal 50, first_page['conversations'].size
    assert first_page['more']

    get '/livechat/inbox/conversations', params: { offset: 50 }
    second_page = response.parsed_body
    assert_equal 3, second_page['conversations'].size
    assert_not second_page['more']
    assert_empty first_page['conversations'].pluck('id') & second_page['conversations'].pluck('id')

    get '/livechat/inbox/conversations', params: { status: 'bogus' }
    assert_equal 'open', response.parsed_body['status']
  end

  test 'the list names the site a thread came from and offers the site filter' do
    Livechat.config.allowed_embed_origins = ['https://www.pricing-site.test']
    embedded = start_conversation(token: 'a', page_url: 'https://www.pricing-site.test/plans')
    embedded.post_visitor_message!('which plan?')
    start_conversation(token: 'b', page_url: 'http://www.example.com/settings').post_visitor_message!('in app')

    as_agent!
    get '/livechat/inbox/conversations'
    body = response.parsed_body
    assert_equal %w[example.com pricing-site.test], body['sites']
    assert_equal({ embedded.id => 'pricing-site.test' },
                 body['conversations'].to_h { |row| [row['id'], row['site']] }.compact)

    get '/livechat/inbox/conversations', params: { site: 'pricing-site.test' }
    assert_equal [embedded.id], response.parsed_body['conversations'].pluck('id')
    assert_equal 'pricing-site.test', response.parsed_body['site']
  end

  test 'the token moves when anything in the list changes' do
    conversation = start_conversation
    conversation.post_visitor_message!('first')

    as_agent!
    get '/livechat/inbox/token'
    before = response.parsed_body['token']
    get '/livechat/inbox/conversations'
    assert_equal before, response.parsed_body['token'], 'the list and the cheap poll agree'

    conversation.post_visitor_message!('second')
    get '/livechat/inbox/token'
    assert_not_equal before, response.parsed_body['token']
  end

  test 'opening a thread returns it in order and marks it read' do
    conversation = start_conversation(visitor_label: 'Grace')
    conversation.post_visitor_message!('help')
    conversation.post_agent_message!(body: 'On it', agent_id: '1', agent_label: 'Ada')
    conversation.resolve_by!('Ada')

    as_agent!
    get "/livechat/inbox/conversations/#{conversation.id}"

    assert_response :ok
    body = response.parsed_body
    assert_equal 'resolved', body['conversation']['status']
    assert_equal 0, body['conversation']['unread']
    assert_equal false, body['typing']
    assert_nil body['cable']

    visitor, agent, system = body['messages']
    assert_equal({ 'author' => 'visitor', 'name' => 'Grace', 'body' => 'help', 'attachments' => [] },
                 visitor.slice('author', 'name', 'body', 'attachments'))
    assert_equal({ 'author' => 'agent', 'name' => 'Ada', 'body' => 'On it' },
                 agent.slice('author', 'name', 'body'))
    assert_equal({ 'author' => 'system', 'event' => 'resolved', 'agent' => 'Ada' },
                 system.slice('author', 'event', 'agent'))
    assert_includes system['text'], 'Ada'
    body['messages'].each { |message| assert Time.iso8601(message['created_at']) }

    assert_equal 0, conversation.messages.from_visitor.unread.count
  end

  test 'polling returns only newer messages and says when the visitor types' do
    conversation = start_conversation
    first = conversation.post_visitor_message!('one')
    conversation.post_visitor_message!('two')
    conversation.typing!('visitor')

    as_agent!
    get "/livechat/inbox/conversations/#{conversation.id}/messages", params: { after: first.id }

    assert_response :ok
    assert_equal ['two'], response.parsed_body['messages'].pluck('body')
    assert_equal true, response.parsed_body['typing']
    assert_equal 'open', response.parsed_body['status']
    assert_equal 0, conversation.messages.from_visitor.unread.count
  end

  test 'an unknown or another tenant’s thread is a JSON 404' do
    Livechat.config.tenant = ->(request) { request.host.split('.').first }
    as_agent!
    host! 'a.example.com'
    theirs = Livechat::Conversation.create!(visitor_token: 'x', tenant: 'b')

    get '/livechat/inbox/conversations/999999'
    assert_response :not_found
    assert_equal ['Not found'], response.parsed_body['errors']

    get "/livechat/inbox/conversations/#{theirs.id}"
    assert_response :not_found
    post "/livechat/inbox/conversations/#{theirs.id}/messages", params: { body: 'cross-tenant' }
    assert_response :not_found
    assert_equal 0, theirs.messages.count

    get '/livechat/inbox/conversations'
    assert_equal [], response.parsed_body['conversations']
  end

  test 'replying signs the message, marks the thread read and emails the visitor' do
    Livechat.config.mailer_from = 'support@example.com'
    conversation = start_conversation(visitor_email: 'grace@example.com')
    conversation.post_visitor_message!('hello?')

    as_agent!
    assert_emails 1 do
      post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { body: '  Hi Grace  ' }
    end

    assert_response :created
    message = response.parsed_body['message']
    assert_equal({ 'author' => 'agent', 'name' => 'Ada Lovelace', 'body' => 'Hi Grace' },
                 message.slice('author', 'name', 'body'))
    assert_equal 0, conversation.messages.from_visitor.unread.count
  end

  test 'an empty reply is a 422 with the errors' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello?')

    as_agent!
    post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { body: '   ' }

    assert_response :unprocessable_entity
    assert_predicate response.parsed_body['errors'], :present?
    assert_equal 1, conversation.messages.count
  end

  test 'a reply can be files alone' do
    skip 'Active Storage is not loaded' unless Livechat.attachments_enabled?

    conversation = start_conversation
    conversation.post_visitor_message!('see attached?')
    png = fixture_file_upload('pixel.png', 'image/png')

    as_agent!
    post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { files: [png] }

    assert_response :created
    attachment = response.parsed_body['message']['attachments'].sole
    assert_equal 'pixel.png', attachment['name']
    assert attachment['image']
  end

  test 'resolve and reopen return the thread and are no-ops when repeated' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello?')

    as_agent!
    post "/livechat/inbox/conversations/#{conversation.id}/resolve"
    assert_response :ok
    assert_equal 'resolved', response.parsed_body['conversation']['status']
    post "/livechat/inbox/conversations/#{conversation.id}/resolve"
    assert_equal 1, conversation.messages.where(author_type: 'system').count

    post "/livechat/inbox/conversations/#{conversation.id}/reopen"
    assert_response :ok
    assert_equal 'open', response.parsed_body['conversation']['status']
    assert_equal %w[resolved reopened], conversation.messages.where(author_type: 'system').chronological.pluck(:event)
  end

  test 'typing is a hint the visitor can see' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello?')

    as_agent!
    post "/livechat/inbox/conversations/#{conversation.id}/typing"

    assert_response :no_content
    assert conversation.typing?('agent')
  end

  test 'an agent writes first to a visitor find_visitor knows, then into the same thread' do
    grace = fake_user(id: 7, name: 'Grace Hopper', email: 'grace@example.com')
    Livechat.config.find_visitor = ->(id) { grace if id == '7' }
    as_agent!

    get '/livechat/inbox/visitors/7'
    assert_response :ok
    assert_equal({ 'id' => '7', 'label' => 'Grace Hopper', 'email' => 'grace@example.com' },
                 response.parsed_body['visitor'])
    assert_nil response.parsed_body['conversation_id']

    post '/livechat/inbox/conversations', params: { visitor_id: '7', body: 'Your invoice is ready' }
    assert_response :created
    conversation_id = response.parsed_body['conversation']['id']
    assert_equal 'Your invoice is ready', response.parsed_body['message']['body']
    assert_equal '7', Livechat::Conversation.find(conversation_id).visitor_id

    post '/livechat/inbox/conversations', params: { visitor_id: '7', body: 'And one more thing' }
    assert_equal conversation_id, response.parsed_body['conversation']['id']

    get '/livechat/inbox/visitors/7'
    assert_equal conversation_id, response.parsed_body['conversation_id']
  end

  test 'writing first to an unknown visitor is a 404 that names the setting' do
    as_agent!

    get '/livechat/inbox/visitors/7'
    assert_response :not_found
    assert_includes response.parsed_body['errors'].sole, 'find_visitor'

    post '/livechat/inbox/conversations', params: { visitor_id: '7', body: 'hello' }
    assert_response :not_found
    assert_equal 0, Livechat::Conversation.count
  end

  test 'with Action Cable on, the list and thread carry signed streams' do
    Livechat.config.action_cable = true
    skip 'Action Cable is not loaded' unless Livechat.action_cable_enabled?

    conversation = start_conversation
    conversation.post_visitor_message!('hello?')
    as_agent!

    get '/livechat/inbox/conversations'
    assert_equal Livechat.config.action_cable_url, response.parsed_body['cable']['url']
    assert_predicate response.parsed_body['cable']['stream'], :present?

    get "/livechat/inbox/conversations/#{conversation.id}"
    assert_predicate response.parsed_body['cable']['stream'], :present?
  end
end
