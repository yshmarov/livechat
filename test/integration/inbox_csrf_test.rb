# frozen_string_literal: true

require 'test_helper'

class InboxCsrfTest < ActionDispatch::IntegrationTest
  setup do
    as_agent!
    @forgery_protection = ActionController::Base.allow_forgery_protection
    @per_form_tokens = ActionController::Base.per_form_csrf_tokens
    ActionController::Base.allow_forgery_protection = true
    ActionController::Base.per_form_csrf_tokens = true
    @conversation = start_conversation
    @conversation.post_visitor_message!('A protected thread')
  end

  teardown do
    ActionController::Base.allow_forgery_protection = @forgery_protection
    ActionController::Base.per_form_csrf_tokens = @per_form_tokens
  end

  test 'status and reply endpoints reject missing CSRF tokens' do
    post "/livechat/inbox/conversations/#{@conversation.id}/resolve"
    assert_response :unprocessable_entity
    assert @conversation.reload.open?

    assert_no_difference -> { @conversation.messages.count } do
      post "/livechat/inbox/conversations/#{@conversation.id}/messages", params: { body: 'An unverified reply' }
      assert_response :unprocessable_entity
    end
  end

  test 'the JSON API rejects writes without a token and accepts the session token as a header' do
    post "/livechat/inbox/conversations/#{@conversation.id}/resolve", as: :json
    assert_response :unprocessable_entity
    assert @conversation.reload.open?

    # The session-wide token, as dashboard.js reads it from the page's config
    # block and sends it on every write. Per-form tokens stay on throughout.
    get '/livechat'
    token = inbox_config['csrf_token']

    post "/livechat/inbox/conversations/#{@conversation.id}/messages",
         params: { body: 'A verified reply' }, headers: { 'X-CSRF-Token' => token }
    assert_response :created
    post "/livechat/inbox/conversations/#{@conversation.id}/resolve", headers: { 'X-CSRF-Token' => token }
    assert_response :ok
    assert @conversation.reload.resolved?
  end

  test 'an allowlisted embed origin does not exempt the inbox API from CSRF' do
    Livechat.config.allowed_embed_origins = ['https://marketing.example']

    post "/livechat/inbox/conversations/#{@conversation.id}/messages",
         params: { body: 'From the marketing site' }, headers: { 'Origin' => 'https://marketing.example' }

    assert_response :unprocessable_entity
    assert_equal 1, @conversation.messages.count
  end
end
