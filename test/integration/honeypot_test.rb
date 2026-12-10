# frozen_string_literal: true

require 'test_helper'

class HoneypotTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  setup do
    Livechat.config.mailer_from = 'chat@example.com'
    Livechat.config.agent_emails = ['team@example.com']
  end

  test 'a guest message that fills the hidden field looks accepted and leaves nothing behind' do
    seen = []
    Livechat.config.on_visitor_message = ->(message) { seen << message }

    assert_no_enqueued_emails do
      post '/livechat/widget/messages', params: { body: 'Buy cheap pills', website: 'http://spam.example' },
                                        as: :json
    end

    assert_response :created
    assert_equal 'Buy cheap pills', response.parsed_body['message']['body']
    assert_equal 'visitor', response.parsed_body['message']['author']
    assert_equal 0, Livechat::Conversation.count
    assert_equal 0, Livechat::Message.count
    assert_nil cookies['livechat_vid']
    assert_empty seen
  end

  test 'the multipart path is checked too' do
    post '/livechat/widget/messages',
         params: { body: 'spam', website: 'x', files: [fixture_file_upload('pixel.png', 'image/png')] }

    assert_response :created
    assert_equal 0, Livechat::Conversation.count
  end

  test 'an empty hidden field is a real visitor' do
    post '/livechat/widget/messages', params: { body: 'hello', website: '' }, as: :json

    assert_response :created
    assert_equal 1, Livechat::Conversation.count
  end

  test 'a guest email that fills the hidden field is not saved' do
    post '/livechat/widget/messages', params: { body: 'hello' }, as: :json

    post '/livechat/widget/email', params: { email: 'bot@example.com', website: 'x' }, as: :json

    assert_response :no_content
    assert_nil Livechat::Conversation.last.visitor_email
  end

  test 'signed-in visitors skip the check' do
    sign_in!
    post '/livechat/widget/messages', params: { body: 'hello', website: 'autofilled' }, as: :json

    assert_response :created
    assert_equal '42', Livechat::Conversation.last.visitor_id
  end
end
