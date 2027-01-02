# frozen_string_literal: true

require 'test_helper'

class GuestEmailTest < ActionDispatch::IntegrationTest
  setup { Livechat.config.guest_email_required = true }

  def write(body = 'What does it cost?', **params)
    post '/livechat/widget/messages', params: { body: body, **params }, as: :json
  end

  test 'a first message with an email starts the conversation and keeps the address' do
    write email: ' ann@example.com '

    assert_response :created
    assert_equal 'ann@example.com', Livechat::Conversation.last.visitor_email
  end

  test 'a first message without a usable email leaves nothing behind' do
    [nil, '', 'ann', 'ann@gmail', 'ann example@gmail.com', "#{'a' * 250}@example.com"].each do |email|
      write email: email

      assert_response :unprocessable_entity, "accepted #{email.inspect}"
      assert response.parsed_body['email_required']
    end
    assert_equal 0, Livechat::Conversation.count
    assert_nil cookies['livechat_vid']
  end

  test 'a refused address does not use up the daily cap' do
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    Livechat.config.guest_conversations_per_day = 1

    2.times { write email: 'ann@gmail' }
    write email: 'ann@gmail.com'

    assert_response :created
  ensure
    Rails.cache = original
  end

  test 'the refusal is in the language of the page' do
    write locale: 'fr'

    assert_equal [I18n.t('livechat.email_required', locale: :fr)], response.parsed_body['errors']
  end

  test 'only the first message needs one, also after the thread was resolved' do
    write email: 'ann@example.com'
    write 'And for 300 people?'
    assert_response :created

    Livechat::Conversation.last.resolve_by!('Bob')
    write 'One more question'

    assert_response :created
    assert_equal 1, Livechat::Conversation.count
    assert_equal 'ann@example.com', Livechat::Conversation.last.visitor_email
  end

  test 'a guest whose thread began before the setting is not stopped' do
    Livechat.config.guest_email_required = false
    write
    Livechat.config.guest_email_required = true
    write 'Still here'

    assert_response :created
  end

  test 'a signed-in visitor is never asked, and cannot pass another address' do
    sign_in!
    write email: 'someone@else.example'

    assert_response :created
    assert_equal 'ada@example.com', Livechat::Conversation.last.visitor_email
  end

  test 'guests may stay anonymous by default' do
    Livechat.config.guest_email_required = Livechat::Configuration.new.guest_email_required
    write

    assert_response :created
    assert_nil Livechat::Conversation.last.visitor_email
  end
end
