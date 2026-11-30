# frozen_string_literal: true

require 'test_helper'

class EmbedSystemTest < ApplicationSystemTestCase
  setup do
    @polls = 0
    @subscriber = ActiveSupport::Notifications.subscribe('process_action.action_controller') do |*, payload|
      @polls += 1 if payload[:controller] == 'Livechat::VisitorController' && payload[:action] == 'show'
    end
  end

  teardown { ActiveSupport::Notifications.unsubscribe(@subscriber) }

  test 'a visitor who never wrote costs no request beyond the embed script' do
    visit '/embedded'
    assert_selector '#lvc-launcher'
    settle

    assert_equal 0, @polls
  end

  test 'a guest who wrote still sees the badge for a reply on their next page view' do
    Livechat.config.attach_files = false
    visit '/embedded'
    find('#lvc-launcher').click
    within '#lvc-panel' do
      fill_in 'Write a message…', with: 'Do you support SSO?'
      click_button 'Send'
      assert_selector '.lvc-msg.lvc-visitor', text: 'Do you support SSO?'
    end
    execute_script('window.Livechat.close()') # the next page starts closed, so the badge counts

    Livechat::Conversation.last.post_agent_message!(body: 'Yes, SAML.', agent_id: '1', agent_label: 'Ada')
    visit '/embedded'

    assert_selector '#lvc-badge', text: '1'
  end

  private

  # The widget's first request, if it makes one, leaves as soon as it mounts.
  def settle
    page.evaluate_async_script('setTimeout(arguments[0], 500)')
  end
end
