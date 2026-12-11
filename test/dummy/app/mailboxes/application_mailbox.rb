# frozen_string_literal: true

# What a host writes to turn on replies by email: the livechat route above a
# catch-all, as an app that already receives mail of its own would have it.
class ApplicationMailbox < ActionMailbox::Base
  routing Livechat::InboundEmail.route => "livechat/reply"
  routing all: "catch_all"
end
