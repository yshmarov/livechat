# frozen_string_literal: true

namespace :livechat do
  desc 'Replace raw guest tokens with their SHA-256 digests (idempotent, batched)'
  task digest_guest_tokens: :environment do
    converted = Livechat::Conversation.digest_legacy_tokens!
    puts "Digested #{converted} guest tokens."
  end

  desc 'Create or refresh livechat demo conversations'
  task seed_demo: :environment do
    conversations = Livechat::Seeds.load!
    puts "Seeded #{conversations.size} livechat demo conversations."
  end
end
