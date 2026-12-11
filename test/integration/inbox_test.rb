# frozen_string_literal: true

require 'test_helper'

# The inbox's pages, and what the inbox shows through its JSON API. The pages
# are shells that dashboard.js fills (test/system/inbox_test.rb drives them in
# a browser); inbox_api_test.rb covers the API's contract, and the tests here
# cover the inbox's rules: sites, search, attribution and read state.
class InboxTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  test 'the inbox is forbidden until authorize_agent says otherwise' do
    get '/livechat'
    assert_response :forbidden
    assert_includes response.body, 'authorize_agent'
  end

  test 'dashboard title defaults to LiveChat' do
    as_agent!
    get '/livechat'

    assert_response :ok
    assert_includes response.body, 'name="csp-nonce"'
    assert_includes response.body, 'href="/livechat/dashboard.css?v='
    assert_not_includes response.body, '<style>'
    assert_includes response.body, '<h1>LiveChat</h1>'
    assert_includes response.body, '<title>LiveChat'
  end

  test 'each page hands dashboard.js its mode, the API, a CSRF token and the labels' do
    conversation = start_conversation
    as_agent!

    get '/livechat'
    config = inbox_config
    assert_equal 'index', config['mode']
    assert_equal '/livechat/inbox', config['api']
    assert_equal '/livechat', config['inbox_path']
    assert_predicate config['csrf_token'], :present?
    assert_equal 'en', config['locale']
    assert_equal true, config['attachments']
    assert_equal 'Write your reply…', config['strings']['reply_placeholder']
    assert_equal 'Resolved', config['strings']['status_resolved']
    assert_select '#lvc-inbox', count: 1

    get "/livechat/#{conversation.id}"
    assert_equal 'thread', inbox_config['mode']
    assert_equal conversation.id, inbox_config['conversation_id']
    assert_select '.breadcrumb a[href=?]', '/livechat/'
  end

  test 'the config block cannot be closed early by a value' do
    as_agent!
    Livechat.config.find_visitor = ->(id) { Struct.new(:id, :name, :email).new(id, '</script><b>x', nil) }

    get '/livechat/new?visitor_id=7'

    assert_not_includes response.body, '</script><b>x'
    assert_equal '</script><b>x', inbox_config['visitor']['label']
  end

  test 'an unknown thread is a 404 before any JavaScript runs' do
    as_agent!
    get '/livechat/999999'
    assert_response :not_found
  end

  test 'inbox can render inside a host admin layout' do
    as_agent!
    Livechat.config.agent_layout = 'host_admin'

    get '/livechat'

    assert_response :ok
    assert_includes response.body, 'data-host-admin-layout="livechat"'
    assert_equal 'index', inbox_config['mode']
  end

  test 'a thread names the site it came from when that is not the inbox host' do
    embedded = start_conversation(token: 'a', visitor_label: 'Grace',
                                  page_url: 'https://www.pricing-site.test/plans/annual')
    embedded.post_visitor_message!('which plan?')
    local = start_conversation(token: 'b', visitor_label: 'Ada', page_url: 'https://example.com/settings')
    local.post_visitor_message!('from the app')
    dev = start_conversation(token: 'c', visitor_label: 'Alan', page_url: 'http://localhost:8080/')
    dev.post_visitor_message!('from a local proxy')

    as_agent!
    get '/livechat/inbox/conversations'
    sites = response.parsed_body['conversations'].to_h { |row| [row['name'], row['site']] }
    # The app's own host gets none, and it is the host, never the page.
    assert_equal({ 'Grace' => 'pricing-site.test', 'Ada' => nil, 'Alan' => 'localhost:8080' }, sites)
    assert_not_includes response.body, '/plans/annual'
    assert_not_includes response.body, 'example.com/settings'

    get "/livechat/inbox/conversations/#{embedded.id}"
    assert_equal 'pricing-site.test', response.parsed_body['conversation']['site']
  end

  test 'no site filter until the widget is embedded somewhere else' do
    start_conversation(page_url: 'https://pricing-site.test/').post_visitor_message!('hi')
    as_agent!

    get '/livechat/inbox/conversations'
    assert_equal [], response.parsed_body['sites']

    get '/livechat/inbox/conversations', params: { site: 'pricing-site.test' } # unoffered: ignored
    assert_nil response.parsed_body['site']
    assert_equal ['hi'], response.parsed_body['conversations'].pluck('preview')
  end

  test 'narrows the list to one site, offered from the embed allowlist' do
    start_conversation(token: 'a', visitor_label: 'Grace', page_url: 'http://www.pricing-site.test/plans')
      .post_visitor_message!('which plan?')
    start_conversation(token: 'b', visitor_label: 'Alan', page_url: 'https://docs-site.test')
      .post_visitor_message!('a docs question')
    start_conversation(token: 'c', visitor_label: 'Ada', page_url: 'https://www.example.com/settings')
      .post_visitor_message!('from the app')
    start_conversation(token: 'd', visitor_label: 'Mallory', page_url: 'https://pricing-site.test.evil.example/')
      .post_visitor_message!('not the pricing site')
    Livechat.config.allowed_embed_origins = ->(_request) { %w[https://www.pricing-site.test https://docs-site.test] }
    as_agent!

    names = lambda do |params|
      get '/livechat/inbox/conversations', params: params
      response.parsed_body['conversations'].pluck('name').sort
    end

    get '/livechat/inbox/conversations'
    assert_equal %w[example.com pricing-site.test docs-site.test], response.parsed_body['sites']
    assert_equal ['Grace'], names.call(site: 'pricing-site.test')
    assert_equal 'pricing-site.test', response.parsed_body['site']
    assert_equal ['Alan'], names.call(site: 'docs-site.test')
    assert_equal ['Ada'], names.call(site: 'example.com')
    assert_equal [], names.call(site: 'pricing-site.test', q: 'nothing-matches')
    assert_equal %w[Ada Alan Grace Mallory], names.call(site: 'evil.example')
  end

  test 'search matches visitor identity and message bodies, scoped to the tab' do
    billing = start_conversation(token: 'a', visitor_label: 'Grace')
    billing.post_visitor_message!('my INVOICE looks wrong')
    other = start_conversation(token: 'b', visitor_email: 'invoice-team@example.com')
    other.post_visitor_message!('hello')
    resolved = start_conversation(token: 'c')
    resolved.post_visitor_message!('invoice question')
    resolved.resolve_by!('Ada')

    as_agent!
    ids = lambda do |params|
      get '/livechat/inbox/conversations', params: params
      response.parsed_body['conversations'].pluck('id').sort
    end

    assert_equal [billing.id, other.id].sort, ids.call(q: 'invoice') # body and email, open tab only
    assert_equal [resolved.id], ids.call(q: 'invoice', status: 'resolved')
    assert_equal [], ids.call(q: 'nothing-matches-this')
  end

  test 'the list names each agent who worked a thread once' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello')
    conversation.post_agent_message!(body: 'hi', agent_id: 1, agent_label: 'Ada')
    conversation.post_agent_message!(body: 'me too', agent_id: 2, agent_label: 'Grace')
    conversation.post_agent_message!(body: 'again', agent_id: 1, agent_label: 'Ada')

    as_agent!
    get '/livechat/inbox/conversations'
    assert_equal %w[Ada Grace], response.parsed_body['conversations'].sole['agents'].sort
  end

  test 'opening a thread marks visitor messages as read' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello')

    as_agent!
    get "/livechat/#{conversation.id}"
    assert_response :ok
    assert_equal 1, conversation.reload.unread_from_visitor_count, 'the page alone reads nothing'

    get "/livechat/inbox/conversations/#{conversation.id}"
    assert_equal 0, conversation.reload.unread_from_visitor_count
  end

  test 'replies are signed with the agent label' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello')

    as_agent!
    post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { body: 'On it!' }
    assert_response :created

    message = conversation.messages.chronological.last
    assert_equal 'agent', message.author_type
    assert_equal '42', message.agent_id
    assert_equal 'Ada Lovelace', message.agent_label
  end

  test 'two agents in one thread are distinct' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello')

    as_agent!(user: fake_user(id: 1, name: 'Ada', email: 'ada@example.com'))
    post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { body: 'Looking into it' }

    as_agent!(user: fake_user(id: 2, name: 'Grace', email: 'grace@example.com'))
    post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { body: 'Fixed!' }

    get "/livechat/inbox/conversations/#{conversation.id}"
    agents = response.parsed_body['messages'].select { |m| m['author'] == 'agent' }
    assert_equal %w[Ada Grace], agents.pluck('name')
  end

  test 'a user-less agent still gets an attribution' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello')

    Livechat.config.authorize_agent = ->(_request) { true } # but no current_user
    post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { body: 'hi' }

    message = conversation.messages.chronological.last
    assert_equal '0', message.agent_id
    assert_equal 'Support', message.agent_label
  end

  test 'resolve and reopen leave system messages signed by the agent, as localized lines' do
    conversation = start_conversation
    conversation.post_visitor_message!('hello')

    as_agent!
    post "/livechat/inbox/conversations/#{conversation.id}/resolve"
    assert conversation.reload.resolved?
    assert_equal 'Ada Lovelace', conversation.messages.where(event: 'resolved').last.agent_label

    get "/livechat/inbox/conversations/#{conversation.id}/messages", params: { after: 0 }
    system = response.parsed_body['messages'].find { |m| m['author'] == 'system' }
    assert_match(/Ada Lovelace resolved/, system['text'])

    post "/livechat/inbox/conversations/#{conversation.id}/reopen"
    assert conversation.reload.open?
  end

  test 'polling returns messages after an id for live append, and marks them read' do
    conversation = start_conversation
    first = conversation.post_visitor_message!('hello')

    as_agent!
    conversation.post_agent_message!(body: 'hi there', agent_id: 1, agent_label: 'Ada')
    visitor_reply = conversation.post_visitor_message!('one more thing')

    get "/livechat/inbox/conversations/#{conversation.id}/messages", params: { after: first.id }
    body = response.parsed_body
    assert_equal(%w[agent visitor], body['messages'].pluck('author'))
    assert_equal 'Ada', body['messages'].first['name']
    assert_equal 'one more thing', body['messages'].last['body']
    assert visitor_reply.reload.read? # the agent is looking at the thread
  end

  test 'agent replies notify the visitor by email' do
    conversation = start_conversation(visitor_email: 'guest@example.com')
    conversation.post_visitor_message!('hello')
    Livechat.config.mailer_from = 'chat@example.com'

    as_agent!
    assert_difference -> { ActiveJob::Base.queue_adapter.enqueued_jobs.size }, 1 do
      post "/livechat/inbox/conversations/#{conversation.id}/messages", params: { body: 'We are on it' }
    end
  end

  test 'the old form and poll endpoints are gone' do
    conversation = start_conversation
    as_agent!

    post "/livechat/#{conversation.id}/messages", params: { body: 'x' }
    assert_response :not_found
    get '/livechat/poll'
    assert_response :not_found # read as a conversation id that does not exist
  end

  test 'dashboard script is served same-origin' do
    get '/livechat/dashboard.js'
    assert_response :ok
    assert_includes response.body, 'livechat dashboard'

    get '/livechat/dashboard.css'
    assert_response :ok
    assert_equal 'text/css', response.media_type
    assert_includes response.body, '.thread'
    assert_includes response.body, '.lvc-convo .detail-panel { flex: 1 1 auto; min-height: 0; }'
  end
end
