# frozen_string_literal: true

require 'test_helper'
require 'rake'

# Rails loads an engine's lib/tasks/*.rake on its own; loading the file again
# from a rake_tasks block defined every task twice, so `bin/rails livechat:…`
# ran its body twice.
class RakeTasksTest < ActiveSupport::TestCase
  setup do
    @original = Rake.application
    Rake.application = Rake::Application.new
    Rails.application.load_tasks
  end

  teardown { Rake.application = @original }

  test 'each livechat task is defined once' do
    %w[livechat:digest_guest_tokens livechat:seed_demo].each do |name|
      assert_equal 1, Rake::Task[name].actions.size, "#{name} runs its body more than once"
    end
  end

  test 'the guest token task reports its work once' do
    start_conversation.update_columns(visitor_token: 'raw-legacy-token')

    out, = capture_io { Rake::Task['livechat:digest_guest_tokens'].invoke }

    assert_equal "Digested 1 guest tokens.\n", out
  end
end
