# frozen_string_literal: true

module Livechat
  class MessagesController < DashboardController
    def create
      conversation = tenant_conversations.find(params[:conversation_id])
      message = conversation.reply_by!(current_visitor, body: params[:body].to_s.strip, files: params[:files])

      redirect_back fallback_location: conversation_path(conversation, anchor: "message-#{message.id}")
    rescue ActiveRecord::RecordInvalid => e
      redirect_back fallback_location: conversation_path(conversation), alert: e.record.errors.full_messages.first
    end
  end
end
