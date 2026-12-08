# frozen_string_literal: true

require 'rails/generators'
require 'rails/generators/active_record'
require_relative '../migration_helpers'

module Livechat
  module Generators
    # For apps that installed livechat before 1.11: adds the nullable `tenant`
    # column (and its index) to livechat_conversations. A fresh install already
    # has it. Additive: existing threads keep a nil tenant (the single shared
    # desk), so nothing changes until config.tenant is set.
    #
    #   bin/rails generate livechat:tenant && bin/rails db:migrate
    class TenantGenerator < Rails::Generators::Base
      include ActiveRecord::Generators::Migration
      include MigrationHelpers

      source_root File.expand_path('templates', __dir__)

      desc 'Adds the tenant column to livechat_conversations (multi-tenancy upgrade).'

      def create_migration_file
        migration_template 'add_tenant_to_livechat_conversations.rb.tt',
                           'db/migrate/add_tenant_to_livechat_conversations.rb'
      end

      def post_install
        say "\ntenant column queued. Run `rails db:migrate`, then set", :green
        say 'config.tenant in config/initializers/livechat.rb to give each tenant its own desk.'
        say 'Existing threads keep a nil tenant, which no desk shows once tenancy is on. Move them to one:'
        say '  Livechat::Conversation.where(tenant: nil).update_all(tenant: "global")'
      end
    end
  end
end
