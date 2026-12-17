# frozen_string_literal: true

require 'test_helper'

# config.tenant: one mount, a private desk per tenant (keyed here by subdomain).
class TenantTest < ActionDispatch::IntegrationTest
  setup { Livechat.config.tenant = ->(request) { request.host.split('.').first.presence } }

  # An install from before 1.11, which never ran livechat:tenant. The drop
  # happens inside the test's transaction and is rolled back with it.
  def without_tenant_column
    connection = Livechat::Conversation.connection
    connection.remove_index :livechat_conversations, %i[tenant status]
    connection.remove_column :livechat_conversations, :tenant
    Livechat::Conversation.reset_column_information
    yield
  ensure
    connection.add_column :livechat_conversations, :tenant, :string
    connection.add_index :livechat_conversations, %i[tenant status]
    Livechat::Conversation.reset_column_information
  end

  def visitor_post(host, body)
    host! host
    post '/livechat/widget/messages', params: { body: body }, as: :json
    assert_response :created
  end

  test 'a guest gets a thread per tenant, stamped with it' do
    visitor_post 'a.example.com', 'hello A'
    visitor_post 'b.example.com', 'hello B'
    assert_equal %w[a b], Livechat::Conversation.chronological.pluck(:tenant)
  end

  test 'a signed-in visitor gets one thread per tenant, not one across tenants' do
    sign_in!
    visitor_post 'a.example.com', 'hello A'
    visitor_post 'b.example.com', 'hello B'
    assert_equal [%w[a 42], %w[b 42]], Livechat::Conversation.chronological.pluck(:tenant, :visitor_id)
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

    get '/livechat/inbox/conversations'
    assert_equal ['from A'], response.parsed_body['conversations'].pluck('preview')

    get "/livechat/#{b.id}"
    assert_response :not_found
    get "/livechat/inbox/conversations/#{b.id}"
    assert_response :not_found
    post "/livechat/inbox/conversations/#{b.id}/messages", params: { body: 'leak' }
    assert_response :not_found
    post "/livechat/inbox/conversations/#{b.id}/resolve"
    assert_response :not_found
    assert_equal 0, b.messages.from_agent.count

    get '/livechat/inbox/token'
    token = response.parsed_body['token']
    b.post_visitor_message!('more from B')
    get '/livechat/inbox/token'
    assert_equal token, response.parsed_body['token'], "another tenant's activity moved the poll token"
  end

  test 'with config.tenant nil, it behaves as 1.10 did, scoping nothing' do
    Livechat.config.tenant = nil
    assert_not Livechat.tenancy?
    Livechat::Conversation.create!(visitor_token: 'old', tenant: 'a').post_visitor_message!('stamped before')
    visitor_post 'a.example.com', 'hello'
    assert_nil Livechat::Conversation.last.tenant
    as_agent!
    get '/livechat/inbox/conversations'
    assert_equal ['hello', 'stamped before'].sort, response.parsed_body['conversations'].pluck('preview').sort
  end

  test 'with tenancy off, an install that never ran livechat:tenant still works' do
    Livechat.config.tenant = nil
    without_tenant_column do
      visitor_post 'a.example.com', 'hello'
      as_agent!
      get '/livechat'
      assert_response :ok
      get '/livechat/inbox/conversations'
      assert_equal ['hello'], response.parsed_body['conversations'].pluck('preview')
      get '/livechat/inbox/token'
      assert_response :ok
    end
  end

  test 'with tenancy off, a conversation the host creates directly shows in the inbox and the widget' do
    Livechat.config.tenant = nil
    Livechat::Conversation.create!(visitor_id: '42').post_visitor_message!('made by the host')
    as_agent!
    get '/livechat/inbox/conversations'
    assert_equal ['made by the host'], response.parsed_body['conversations'].pluck('preview')
    get '/livechat/widget/conversation', as: :json
    assert_equal ['made by the host'], response.parsed_body['messages'].pluck('body')
  end

  test 'with tenancy on, a request the resolver cannot place is turned away' do
    Livechat.config.tenant = ->(_request) {}
    Livechat::Conversation.create!(visitor_token: 'old').post_visitor_message!('untenanted')
    host! 'a.example.com'

    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json
    assert_response :forbidden
    get '/livechat/widget/conversation', as: :json
    assert_response :forbidden
    assert_equal 1, Livechat::Conversation.count

    as_agent!
    get '/livechat'
    assert_response :forbidden
    assert_not_includes response.body, 'untenanted'
  end

  test 'the resolver runs once per request, even when it places nobody' do
    calls = 0
    Livechat.config.tenant = lambda { |request|
      calls += 1
      request.host.split('.').first.presence
    }
    host! 'a.example.com'

    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json
    assert_response :created
    assert_equal 1, calls

    as_agent!
    get '/livechat'
    assert_response :ok
    assert_equal 2, calls

    Livechat.config.tenant = lambda { |_request|
      calls += 1
      nil
    }
    get '/livechat'
    assert_response :forbidden
    assert_equal 3, calls
  end

  test 'setting a tenant without the column raises instead of serving an unscoped inbox' do
    without_tenant_column do
      error = assert_raises(ArgumentError) { Livechat::Conversation.for_tenant('a').to_a }
      assert_includes error.message, 'livechat:tenant'
    end
  end

  test 'agent_emails takes the conversation when its callable has a parameter' do
    c = Livechat::Conversation.for_tenant('a').create!(visitor_token: 't')
    no_args = Class.new { def call = ['object@example.com'] }
    one_arg = Class.new { def call(conversation) = ["#{conversation.tenant}-object@example.com"] }
    {
      -> { ['all@example.com'] } => ['all@example.com'],
      ->(conversation) { ["#{conversation.tenant}@example.com"] } => ['a@example.com'],
      proc { |conversation| ["#{conversation.tenant}-proc@example.com"] } => ['a-proc@example.com'],
      no_args.new => ['object@example.com'],
      one_arg.new => ['a-object@example.com']
    }.each do |callable, expected|
      Livechat.config.agent_emails = callable
      assert_equal expected, Livechat.config.agent_email_list(c), callable.inspect
    end
  end

  test 'has_livechat and Livechat.for find nothing for an unsaved record or a blank key' do
    Livechat::Conversation.create!(visitor_token: 'untenanted')
    mine = Livechat::Conversation.for_tenant('acme').create!(visitor_token: 'acme')
    org = Class.new(ActiveRecord::Base) do
      self.table_name = 'livechat_conversations'
      attr_accessor :key

      has_livechat as: :by_key, key: :key.to_proc
      has_livechat
    end

    assert_empty org.new.livechat_conversations
    assert_empty Livechat.for(org.new)
    saved = org.create!(status: 'open', visitor_token: 'org')
    [nil, ''].each do |blank|
      saved.key = blank
      assert_empty saved.by_key, "key #{blank.inspect}"
    end
    saved.key = 'acme'
    assert_equal [mine.id], saved.by_key.pluck(:id)
    assert_empty Livechat::Conversation.for_tenant(nil)
  end

  test 'inbox streams are per tenant' do
    assert_equal 'livechat:inbox', Livechat.inbox_stream(nil)
    assert_equal 'livechat:inbox:a', Livechat.inbox_stream('a')
  end
end
