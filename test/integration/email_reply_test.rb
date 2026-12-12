# frozen_string_literal: true

require 'test_helper'
require 'action_mailbox/test_helper'

# Replies by email, end to end: the visitor's notification carries a Reply-To
# of the conversation's own, and what comes back to it through Action Mailbox
# lands in the thread as the visitor.
class EmailReplyIntegrationTest < ActiveSupport::TestCase
  include ActionMailbox::TestHelper
  include ActionMailer::TestHelper
  include ActiveJob::TestHelper

  VISITOR = 'visitor@example.org'

  setup do
    Livechat.config.mailer_from = 'Support <chat@example.com>'
    Livechat.config.inbound_email_domain = 'in.example.com'
    Livechat.config.agent_emails = ['team@example.com']
    CatchAllMailbox.received = []
    @conversation = start_conversation(visitor_email: VISITOR, status: 'resolved')
    @agent_reply = @conversation.post_agent_message!(body: 'Try clearing your cache.', agent_id: 1, agent_label: 'Ada')
    @address = Livechat::InboundEmail.address_for(@conversation)
  end

  def reply(from: VISITOR, to: @address, body: "It worked, thanks!\n\nOn Thu, Ada <chat@example.com> wrote:\n> Try it",
            headers: {}, &)
    mail = Mail.new do
      from from
      to to
      subject 'Re: Ada replied to you'
      # A part of its own, as mail clients send it: a bare body would be
      # dropped by the Mail gem once a test adds attachments.
      text_part { self.body = body }
      headers.each { |name, value| header[name] = value }
    end
    yield mail if block_given?
    receive_inbound_email_from_source(mail.to_s)
  end

  test 'the reply address is signed, per conversation, on the configured domain' do
    assert_match(/\Alivechat\+#{@conversation.id}-[0-9a-f]{20}@in\.example\.com\z/, @address)
    other = start_conversation(token: 'other')
    refute_equal @address, Livechat::InboundEmail.address_for(other)
    assert_match Livechat::InboundEmail.address_pattern, @address
  end

  test "the visitor's email answers to the conversation, threaded" do
    mail = Livechat::Mailer.new_agent_reply(@agent_reply)

    assert_equal [@address], mail.reply_to
    reference = "livechat-conversation-#{@conversation.id}@in.example.com"
    assert_equal reference, mail.in_reply_to
    assert_equal reference, mail.references
    assert_includes mail.text_part ? mail.text_part.body.to_s : mail.body.to_s,
                    'You can answer by replying to this email.'
  end

  test 'off by default: no Reply-To, no thread headers, no hint' do
    Livechat.config.inbound_email_domain = nil
    mail = Livechat::Mailer.new_agent_reply(@agent_reply)

    assert_nil mail.reply_to
    assert_nil mail.in_reply_to
    assert_nil mail.references
    refute_includes mail.body.to_s, 'replying to this email'
    assert_nil Livechat::InboundEmail.address_for(@conversation)
  end

  test 'a reply lands in the thread as the visitor, reopens it and tells the team' do
    inbound = nil
    assert_enqueued_emails 1 do
      inbound = reply
    end

    message = @conversation.messages.chronological.last
    assert_predicate inbound, :delivered?
    assert_predicate message, :visitor?
    assert_equal 'It worked, thanks!', message.body
    assert_predicate @conversation.reload, :open?
    assert_predicate @agent_reply.reload, :read?, 'the visitor read the reply they answered'
    refute_predicate inbound.reload.raw_email, :attached?, 'the raw email is purged once processed'
    assert_empty CatchAllMailbox.received
  end

  test 'the conversation is found from the envelope recipient too' do
    inbound = reply(to: 'someone-else@example.org', headers: { 'X-Original-To' => @address })

    assert_predicate inbound, :delivered?
    assert_equal 'It worked, thanks!', @conversation.messages.chronological.last.body
  end

  test 'attachments come along, but not the signature part' do
    reply do |mail|
      mail.attachments['shot.png'] = file_fixture('pixel.png').binread
      mail.attachments['notes.txt'] = 'a text file'
      mail.attachments['smime.p7s'] = { mime_type: 'application/pkcs7-signature', content: 'sig' }
    end

    message = @conversation.messages.chronological.last
    assert_equal 'It worked, thanks!', message.body
    assert_equal %w[notes.txt shot.png], message.files.map { |file| file.filename.to_s }.sort
  end

  test 'files over the configured limits are left out rather than failing the reply' do
    Livechat.config.max_attachments = 1
    Livechat.config.max_attachment_size = 50
    reply do |mail|
      mail.attachments['big.txt'] = 'x' * 51
      mail.attachments['one.txt'] = 'first'
      mail.attachments['two.txt'] = 'second'
    end

    message = @conversation.messages.chronological.last
    assert_equal 1, message.files.size
    refute_equal 'big.txt', message.files.first.filename.to_s
  end

  test 'a reply from anyone but the visitor is bounced without a word back' do
    count = @conversation.messages.count
    inbound = nil
    assert_no_enqueued_emails do
      inbound = reply(from: 'forwarded-to@example.net')
    end

    assert_predicate inbound, :bounced?
    assert_equal count, @conversation.messages.count
    assert_empty ActionMailer::Base.deliveries
  end

  test 'a forged or wrong signature finds nothing' do
    forged = @address.sub(/-[0-9a-f]{20}@/, "-#{'0' * 20}@")
    other_id = @address.sub("+#{@conversation.id}-", "+#{@conversation.id + 1}-")

    assert_predicate reply(to: forged), :bounced?
    assert_predicate reply(to: other_id), :bounced?
    assert_nil Livechat::InboundEmail.conversation_for_address(forged)
  end

  test 'auto-replies, lists, bounces and DMARC failures are dropped' do
    count = @conversation.messages.count

    assert_predicate reply(headers: { 'Auto-Submitted' => 'auto-replied' }), :bounced?
    assert_predicate reply(headers: { 'Precedence' => 'bulk' }), :bounced?
    assert_predicate reply(headers: { 'List-Id' => '<list.example.org>' }), :bounced?
    assert_predicate reply(headers: { 'Return-Path' => '<>' }), :bounced?
    assert_predicate reply(headers: { 'Authentication-Results' => 'mx.example.com; spf=pass; dmarc=fail' }), :bounced?
    assert_predicate reply(from: 'MAILER-DAEMON@example.org'), :bounced?
    assert_equal count, @conversation.messages.count
  end

  test 'a DMARC pass, or no verdict at all, is accepted' do
    assert_predicate reply(headers: { 'Authentication-Results' => 'mx.example.com; dmarc=pass' }), :delivered?
    assert_predicate reply(headers: { 'Auto-Submitted' => 'no' }), :delivered?
  end

  test 'a reply with nothing left once the quote is gone is dropped' do
    assert_predicate reply(body: "\n\nOn Thu, Ada <chat@example.com> wrote:\n> Try it"), :bounced?
  end

  test 'mail for other addresses falls through to the host mailbox' do
    inbound = reply(to: 'hello@in.example.com')

    assert_predicate inbound, :delivered?
    assert_equal 1, CatchAllMailbox.received.size
  end

  test 'with replies by email off, nothing routes to livechat' do
    Livechat.config.inbound_email_domain = nil
    reply

    assert_equal 1, CatchAllMailbox.received.size
  end

  test 'a host mailbox can hand an email to receive itself' do
    mail = Mail.new(from: VISITOR, to: @address, body: 'From my own mailbox')

    message = Livechat::InboundEmail.receive(mail)
    assert_equal 'From my own mailbox', message.body
  end

  test 'a visitor without an email on file cannot reply by email' do
    @conversation.update!(visitor_email: nil)

    assert_predicate reply, :bounced?
  end
end
