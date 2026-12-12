# frozen_string_literal: true

require 'test_helper'

# The visitor's new words, out of the email they replied with: each mail
# client quotes the message it answers in its own way, and in the reader's
# language.
class EmailReplyTest < ActiveSupport::TestCase
  FROM = 'chat@example.com'

  def strip(text)
    Livechat::EmailReply.strip(text, addresses: [FROM])
  end

  test 'Gmail: the "On ... wrote:" line and the quote under it go' do
    assert_equal 'Thanks, that worked!', strip(<<~MAIL)
      Thanks, that worked!

      On Thu, Dec 11, 2026 at 10:00 AM Support <chat@example.com> wrote:

      > Try clearing your cache.
    MAIL
  end

  test 'an attribution wrapped before the address is cut from its first half' do
    assert_equal 'Merci !', strip(<<~MAIL)
      Merci !

      Le jeu. 11 déc. 2026 à 10:00, Support <
      chat@example.com> a écrit :

      > Videz le cache.
    MAIL
  end

  test 'an attribution in any language is found by the address it names' do
    assert_equal 'Danke', strip(<<~MAIL)
      Danke
      Am 11.12.2026 um 10:00 schrieb Support <chat@example.com>:
      > Cache leeren.
    MAIL
  end

  test 'English attribution wrapped over two lines without our address' do
    assert_equal 'Yes please', strip(<<~MAIL)
      Yes please

      On Thu, Dec 11, 2026 at 10:00 AM Someone Else
      wrote:
      > hello
    MAIL
  end

  test 'Outlook: the divider and header block go' do
    assert_equal 'Here is the order number: 1234', strip(<<~MAIL)
      Here is the order number: 1234

      ________________________________
      From: Support <chat@example.com>
      Sent: Thursday, December 11, 2026 10:00 AM
      Subject: Support replied to you
    MAIL
  end

  test 'a header block without a divider is found by its From line' do
    assert_equal 'ok', strip(<<~MAIL)
      ok

      *From:* Support <chat@example.com>
      *Sent:* Thursday
    MAIL
  end

  test 'signatures and mobile footers go' do
    assert_equal 'See you', strip("See you\n\n-- \nAda Lovelace\nAnalytical Engines Ltd")
    assert_equal 'On my way', strip("On my way\n\nSent from my iPhone")
  end

  test 'interleaved quoted lines go, answers between them stay' do
    assert_equal "Yes\n\nTuesday", strip("> Does it fail?\nYes\n\n> Since when?\nTuesday")
  end

  test 'a line that merely starts with "On" is kept' do
    assert_equal "On second thought, cancel it.\nThanks", strip("On second thought, cancel it.\nThanks")
  end

  test 'mentioning the address in a sentence is not an attribution' do
    text = 'I wrote to chat@example.com yesterday too'
    assert_equal text, strip(text)
  end

  test 'HTML-only email: quote containers go and the text keeps its lines' do
    html = <<~HTML
      <html><head><style>p{}</style></head><body>
      <div>First line<br>Second line</div>
      <div class="gmail_quote"><div>On Thu, Support wrote:</div><blockquote>old</blockquote></div>
      </body></html>
    HTML
    mail = Mail.new { content_type 'text/html; charset=UTF-8' }
    mail.body = html

    assert_equal "First line\nSecond line", Livechat::EmailReply.text(mail, addresses: [FROM])
  end

  test 'Outlook HTML: everything after the reply marker goes' do
    html = '<div>Fixed, thanks</div><hr><div id="divRplyFwdMsg">From: Support</div><div>old text</div>'
    mail = Mail.new { content_type 'text/html; charset=UTF-8' }
    mail.body = html

    assert_equal 'Fixed, thanks', Livechat::EmailReply.text(mail)
  end

  test 'multipart email prefers the text part' do
    mail = Mail.new do
      text_part { body "plain words\n\nOn Thu, Dec 11, 2026, Support <chat@example.com> wrote:\n> old" }
      html_part { body '<p>html words</p>' }
    end

    assert_equal 'plain words', Livechat::EmailReply.text(mail, addresses: [FROM])
  end

  test 'a body in another charset arrives as UTF-8' do
    mail = Mail.new
    mail.content_type = 'text/plain; charset=ISO-8859-1'
    mail.body = 'café'.encode('ISO-8859-1')

    text = Livechat::EmailReply.text(mail)
    assert_equal Encoding::UTF_8, text.encoding
    assert_equal 'café', text
  end
end
