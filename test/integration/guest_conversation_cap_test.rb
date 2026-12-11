# frozen_string_literal: true

require 'test_helper'

class GuestConversationCapTest < ActionDispatch::IntegrationTest
  setup do
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    Livechat.config.guest_conversations_per_day = 2
    Livechat.config.rate_limit = nil
  end

  teardown { Rails.cache = @original_cache }

  def start_as(address, body = 'hi')
    post '/livechat/widget/messages', params: { body: body }, as: :json,
                                      headers: { 'REMOTE_ADDR' => address }
  end

  # A new browser: no cookie, so each message starts a new conversation.
  def new_guest(address, body = 'hi', headers: {})
    session = open_session
    session.post '/livechat/widget/messages', params: { body: body }, as: :json,
                                              headers: { 'REMOTE_ADDR' => address }.merge(headers)
    session
  end

  test 'one address can start only the configured number of conversations a day' do
    statuses = 3.times.map { new_guest('203.0.113.1').response.status }

    assert_equal [201, 201, 429], statuses
    assert_equal 2, Livechat::Conversation.count
  end

  test 'the cap answers with the existing rate limited message' do
    2.times { new_guest('203.0.113.1') }
    session = new_guest('203.0.113.1')

    assert_equal 429, session.response.status
    assert_equal [I18n.t('livechat.error_rate_limited')], session.response.parsed_body['errors']
  end

  test 'another address is counted separately' do
    2.times { new_guest('203.0.113.1') }

    assert_equal 201, new_guest('203.0.113.2').response.status
  end

  test 'replies in an existing conversation are not capped' do
    start_as('203.0.113.1')
    new_guest('203.0.113.1')

    3.times do
      start_as('203.0.113.1', 'again')
      assert_response :created
    end
    assert_equal 2, Livechat::Conversation.count
  end

  test 'signed-in visitors are not capped' do
    sign_in!
    Livechat.config.guest_conversations_per_day = 0

    start_as('203.0.113.1')
    assert_response :created
  end

  test 'the cap is off by default' do
    Livechat.config.guest_conversations_per_day = Livechat::Configuration.new.guest_conversations_per_day
    assert_nil Livechat.config.guest_conversations_per_day
    5.times { assert_equal 201, new_guest('203.0.113.1').response.status }
  end

  test 'nil or false disables the cap' do
    [nil, false].each do |value|
      Livechat.config.guest_conversations_per_day = value
      Rails.cache.clear
      5.times { assert_equal 201, new_guest('203.0.113.1').response.status }
    end
  end

  test 'the counter keys on rate_limit by when it is set' do
    Livechat.config.rate_limit = { to: 1000, within: 60, by: -> { request.headers['X-Visitor'] } }

    statuses = %w[a a a b].map { |who| new_guest('203.0.113.1', headers: { 'X-Visitor' => who }).response.status }

    assert_equal [201, 201, 429, 201], statuses
  end

  test 'the count starts over the next day' do
    2.times { new_guest('203.0.113.1') }
    assert_equal 429, new_guest('203.0.113.1').response.status

    travel_to 1.day.from_now do
      assert_equal 201, new_guest('203.0.113.1').response.status
    end
  end
end
