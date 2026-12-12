# frozen_string_literal: true

# The host's own mailbox for everything else. Records what reached it, so a
# test can tell a reply that went to livechat from one that fell through.
class CatchAllMailbox < ApplicationMailbox
  cattr_accessor :received, default: []

  def process
    self.class.received << mail.message_id
  end
end
