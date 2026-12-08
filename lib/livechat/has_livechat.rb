# frozen_string_literal: true

module Livechat
  # Optional sugar for multi-tenant apps. `has_livechat` on a host model gives
  # it a `.livechat_conversations` relation, keyed by the record's GlobalID —
  # the documented tenant convention:
  #
  #   class Organization < ApplicationRecord
  #     has_livechat
  #   end
  #   organization.livechat_conversations.where(status: 'open')
  #
  # A veneer over `Conversation.for_tenant(...)`: no association, no foreign
  # key, no class-name coupling. Apps that don't want it still get full
  # multi-tenancy through `config.tenant` alone.
  #
  # The write side lines up when the resolver returns the same key, e.g.
  # `config.tenant = ->(request) { Current.organization&.to_gid&.to_s }`.
  # Keyed by something else? Pass a matching resolver:
  # `has_livechat(key: ->(org) { org.subdomain })`, and use it in config.tenant.
  module HasLivechat
    def has_livechat(as: :livechat_conversations, key: nil) # rubocop:disable Naming/PredicatePrefix
      resolver = key || ->(record) { record.to_gid.to_s }

      define_method(as) do
        persisted? ? Livechat::Conversation.for_tenant(resolver.call(self)) : Livechat::Conversation.none
      end
    end
  end
end
