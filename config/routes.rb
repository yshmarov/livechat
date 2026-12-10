# frozen_string_literal: true

Livechat::Engine.routes.draw do
  get 'widget.js', to: 'widgets#show', as: :widget
  get 'embed.js', to: 'widgets#embed', as: :embed
  get 'dashboard.js', to: 'widgets#dashboard', as: :dashboard_script
  get 'dashboard.css', to: 'widgets#dashboard_stylesheet', as: :dashboard_stylesheet

  # The widget's API. Everything is scoped to the requesting visitor —
  # signed-in id or guest cookie — never to an enumerable conversation id.
  scope :widget, as: :widget do
    get 'conversation', to: 'visitor#show'
    post 'messages', to: 'visitor#create'
    post 'typing', to: 'visitor#typing'
    post 'email', to: 'visitor#email'
    post 'read', to: 'visitor#read'
  end

  # Message attachments, gated by the engine (never a public blob URL). One
  # route for both sides — the controller decides whether you're the visitor
  # who owns the thread or an agent. Declared above the conversations catch-all,
  # which is what keeps it from being shadowed — no id constraint needed, and a
  # digits-only one would have made the tables bigint-only (see below).
  get 'attachments/:id', to: 'attachments#show', as: :attachment

  # The visitor's chat as a page. No id: like the widget, it shows whoever
  # loads it their own conversation. Above the catch-all for the same reason.
  get 'chat', to: 'chat#show', as: :chat

  # The inbox as a JSON API (InboxController): what the HTML inbox below shows
  # and does, for a client that renders it itself. Fixed-name and declared
  # above the catch-all, so `inbox` never reads as a conversation id.
  scope :inbox, as: :inbox do
    get 'token', to: 'inbox#token'
    get 'visitors/:visitor_id', to: 'inbox#visitor', as: :visitor
    resources :conversations, controller: 'inbox', only: %i[index show create] do
      member do
        get :messages
        post :messages, action: :reply
        post :typing
        post :resolve
        post :reopen
      end
    end
  end

  # The inbox. Flat, human URLs: the mount path IS the conversation list.
  # No `id: /\d+/` constraint: it made these routes bigint-only, which forced the
  # tables to be bigint too, and a uuid-keyed host could then never attach a file
  # (its active_storage_attachments.record_id is a uuid column). Every fixed-name
  # route above is declared first, so ordering already disambiguates.
  # new and create let an agent write first, to a visitor config.find_visitor
  # can look up. Rails declares new above show, so /new never reads as an id.
  resources :conversations, path: '', only: %i[index show new create] do
    collection do
      get :poll, action: :index_poll
    end
    member do
      get :poll
      post :typing
      post :resolve
      post :reopen
    end
    resources :messages, only: :create
  end

  root to: 'conversations#index'
end
