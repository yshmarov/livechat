# frozen_string_literal: true

require 'test_helper'

# config.tenant: one mount, a private desk per tenant (keyed here by subdomain).
class TenantTest < ActionDispatch::IntegrationTest
  setup { Livechat.config.tenant = ->(request) { request.host.split('.').first.presence } }

  def visitor_post(host, body)
    host! host
    post '/livechat/widget/messages', params: { body: body }, as: :json
    assert_response :created
  end

  test 'a guest gets a thread per tenant, stamped with it' do
    visitor_post 'a.example.com', 'hello A'
    visitor_post 'b.example.com', 'hello B'
    assert_equal %w[a b], Livechat::Conversation.order(:id).pluck(:tenant)
  end

  test 'a signed-in visitor gets one thread per tenant, not one across tenants' do
    sign_in!
    visitor_post 'a.example.com', 'hello A'
    visitor_post 'b.example.com', 'hello B'
    assert_equal [%w[a 42], %w[b 42]], Livechat::Conversation.order(:id).pluck(:tenant, :visitor_id)
    host! 'a.example.com'
    get '/livechat/widget/conversation', as: :json
    assert_equal ['hello A'], response.parsed_body['messages'].pluck('body')
  end

  test 'an agent sees and reaches only their tenant' do
    a = Livechat::Conversation.for_tenant('a').create!(visitor_token: 't1')
    a.post_visitor_message!('from A')
    b = Livechat::Conversation.for_tenant('b').create!(visitor_token: 't2')
    b.post_visitor_message!('from B')
    as_agent!
    host! 'a.example.com'

    get '/livechat'
    assert_includes response.body, 'from A'
    assert_not_includes response.body, 'from B'

    get "/livechat/#{b.id}"
    assert_response :not_found
    post "/livechat/#{b.id}/messages", params: { body: 'leak' }
    assert_response :not_found
    post "/livechat/#{b.id}/resolve"
    assert_response :not_found
    assert_equal 0, b.messages.from_agent.count

    get '/livechat/poll'
    token = response.parsed_body['token']
    b.post_visitor_message!('more from B')
    get '/livechat/poll'
    assert_equal token, response.parsed_body['token'], "another tenant's activity moved the poll token"
  end

  test 'a nil tenant keeps the single shared desk' do
    Livechat.config.tenant = ->(_request) {}
    visitor_post 'a.example.com', 'hello'
    assert_nil Livechat::Conversation.last.tenant
    as_agent!
    get '/livechat'
    assert_includes response.body, 'hello'
  end

  test 'agent_emails can take the conversation' do
    c = Livechat::Conversation.for_tenant('a').create!(visitor_token: 't')
    Livechat.config.agent_emails = ->(conversation) { ["#{conversation.tenant}@example.com"] }
    assert_equal ['a@example.com'], Livechat.config.agent_email_list(c)
    Livechat.config.agent_emails = -> { ['all@example.com'] }
    assert_equal ['all@example.com'], Livechat.config.agent_email_list(c)
  end

  test 'inbox streams are per tenant' do
    assert_equal 'livechat:inbox', Livechat.inbox_stream(nil)
    assert_equal 'livechat:inbox:a', Livechat.inbox_stream('a')
  end
end
