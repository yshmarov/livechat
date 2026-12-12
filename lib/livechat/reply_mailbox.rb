# frozen_string_literal: true

module Livechat
  # The Action Mailbox side of replies by email. Required only once Action
  # Mailbox loads its base class, so an app without Action Mailbox never
  # touches it. Route to it from the app's ApplicationMailbox, above any
  # catch-all:
  #
  #   routing Livechat::InboundEmail.route => "livechat/reply"
  #
  # The work is in Livechat::InboundEmail.receive. An email it drops is marked
  # bounced, which sends nothing back: answering a forged sender would be
  # backscatter. The raw email is purged once processed, so the copy that
  # stays is the chat message in the app's own tables.
  class ReplyMailbox < ActionMailbox::Base
    after_processing :purge_raw_email

    def process
      bounced! unless InboundEmail.receive(mail)
    end

    private

    def purge_raw_email
      inbound_email.raw_email.purge if inbound_email.raw_email.attached?
    end
  end
end
