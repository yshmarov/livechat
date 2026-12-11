# frozen_string_literal: true

require 'test_helper'
require 'rake'

class GuestTokenTest < ActiveSupport::TestCase
  def legacy_row(raw)
    conversation = Livechat::Conversation.create!(visitor_token: 'placeholder')
    Livechat::Conversation.where(id: conversation.id).update_all(visitor_token: raw)
    conversation
  end

  def stored_token(conversation)
    Livechat::Conversation.where(id: conversation.id).pick(:visitor_token)
  end

  test 'the token is stored as a digest, never raw' do
    conversation = start_conversation(token: 'cookie-1')

    assert_equal "sha256:#{Digest::SHA256.hexdigest('cookie-1')}", stored_token(conversation)
    assert_equal 71, stored_token(conversation).length
  end

  test 'digesting is idempotent' do
    conversation = start_conversation(token: 'cookie-1')
    digest = stored_token(conversation)

    conversation.update!(visitor_token: digest)
    assert_equal digest, stored_token(conversation)
    assert_equal digest, Livechat::Conversation.digest_token(Livechat::Conversation.digest_token('cookie-1'))
  end

  test 'a blank token stays blank' do
    assert_nil Livechat::Conversation.new(visitor_token: '').visitor_token
    assert_nil Livechat::Conversation.new(visitor_token: nil).visitor_token
  end

  test 'a guest still finds their conversation by the raw cookie value' do
    guest = start_conversation(token: 'cookie-1')

    assert_equal guest, Livechat::Conversation.for_visitor(visitor_token: 'cookie-1')
    assert_nil Livechat::Conversation.for_visitor(visitor_token: 'cookie-2')
  end

  test 'a legacy plaintext row is still found by its raw cookie' do
    legacy = legacy_row('old-cookie')

    assert_equal legacy, Livechat::Conversation.for_visitor(visitor_token: 'old-cookie')
    assert Livechat::Conversation.guest_token_matches?('old-cookie', 'old-cookie')
  end

  test 'a sha256 cookie is not accepted as a legacy match' do
    digest = Livechat::Conversation.digest_token('victim-cookie')
    legacy = legacy_row(digest)

    assert_nil Livechat::Conversation.for_visitor(visitor_token: digest)
    assert_not Livechat::Conversation.guest_token_matches?(legacy.reload.read_attribute(:visitor_token), digest)

    victim = start_conversation(token: 'victim-cookie')
    assert_nil Livechat::Conversation.for_visitor(visitor_token: Livechat::Conversation.digest_token('victim-cookie'))
    assert_equal victim, Livechat::Conversation.for_visitor(visitor_token: 'victim-cookie')
  end

  test 'claim! adopts digested and legacy guest threads' do
    digested = start_conversation(token: 'cookie-1')
    legacy = legacy_row('cookie-2')

    Livechat::Conversation.claim!(visitor_token: 'cookie-1', visitor_id: 42)
    Livechat::Conversation.claim!(visitor_token: 'cookie-2', visitor_id: 43)

    assert_equal '42', digested.reload.visitor_id
    assert_equal '43', legacy.reload.visitor_id
  end

  test 'claim! ignores a sha256 value' do
    victim = start_conversation(token: 'cookie-1')
    Livechat::Conversation.claim!(visitor_token: Livechat::Conversation.digest_token('cookie-1'), visitor_id: 42)

    assert_nil victim.reload.visitor_id
  end

  test 'digest_legacy_tokens! converts raw rows in batches and is idempotent' do
    legacy = Array.new(5) { |i| legacy_row("old-#{i}") }
    current = start_conversation(token: 'new')
    digest = stored_token(current)

    assert_equal 5, Livechat::Conversation.digest_legacy_tokens!(batch_size: 2)
    legacy.each_with_index do |row, i|
      assert_equal Livechat::Conversation.digest_token("old-#{i}"), stored_token(row)
      assert_equal row, Livechat::Conversation.for_visitor(visitor_token: "old-#{i}")
    end
    assert_equal digest, stored_token(current)

    assert_equal 0, Livechat::Conversation.digest_legacy_tokens!
  end

  test 'the rake task runs the conversion' do
    Rake.application.rake_require('tasks/livechat_tasks', [Livechat::Engine.root.join('lib').to_s])
    Rake::Task.define_task(:environment)
    legacy = legacy_row('rake-cookie')

    assert_output(/Digested 1 guest tokens/) { Rake::Task['livechat:digest_guest_tokens'].execute }
    assert_equal Livechat::Conversation.digest_token('rake-cookie'), stored_token(legacy)
    assert_output(/Digested 0 guest tokens/) { Rake::Task['livechat:digest_guest_tokens'].execute }
  end
end
