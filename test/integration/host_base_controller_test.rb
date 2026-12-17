# frozen_string_literal: true

require 'test_helper'
require 'open3'

# base_controller_class is read once, when DashboardController loads, so a page
# under a host's controller needs a process of its own to render in.
class HostBaseControllerTest < ActiveSupport::TestCase
  SCRIPT = <<~RUBY
    require 'test_helper'
    Livechat.config.base_controller_class = 'HostAdminBaseController'
    Livechat::ConversationsController

    class HostedInboxTest < ActionDispatch::IntegrationTest
      test 'every inbox page renders under the host controller' do
        Livechat.config.authorize_agent = ->(_request) { true }
        conversation = Livechat::Conversation.create!(visitor_token: 'hosted', last_activity_at: Time.current)

        ['/livechat', "/livechat/\#{conversation.id}", '/livechat/inbox/conversations'].each do |path|
          get path
          assert_response :ok, path
        end
        get '/livechat'
        assert_includes response.body, 'data-host-admin-layout'
        assert_includes response.body, 'data-livechat-inbox'
        assert_equal HostAdminBaseController, Livechat::DashboardController.superclass
      end
    end
  RUBY

  test 'the inbox renders when it inherits a host base controller' do
    root = File.expand_path('../..', __dir__)
    output, status = Open3.capture2e(Gem.ruby, "-I#{root}/test", "-I#{root}/lib", '-e', SCRIPT, chdir: root)

    assert_predicate status, :success?, output
  end
end
