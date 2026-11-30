# livechat

[![Gem Version](https://img.shields.io/gem/v/livechat)](https://rubygems.org/gems/livechat)
[![Downloads](https://img.shields.io/gem/dt/livechat)](https://rubygems.org/gems/livechat)
[![CI](https://github.com/yshmarov/livechat/actions/workflows/ci.yml/badge.svg)](https://github.com/yshmarov/livechat/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](MIT-LICENSE)

**In-app support messaging for Rails.** Add a chat button so users can ask for
help from the page where they got stuck. Your team answers from a mounted inbox.
No SaaS account, no third-party script, no separate app, no customer data leaving
your database.

Use it when email is too detached, Intercom is too much, and Chatwoot is another
app you do not want to deploy.

![The livechat widget open over a running Rails app](docs/screenshots/01-widget.png)

## Install

```ruby
# Gemfile
gem "livechat"
```

```bash
bundle install
bin/rails generate livechat:install
bin/rails db:migrate
```

```erb
<%# app/views/layouts/application.html.erb %>
<%= livechat_tag %>
```

That's it. Visit any page, click the bubble, say hi. Answer yourself at
`/livechat`.

Optional demo data:

```bash
bin/rails livechat:seed_demo
```

It creates two idempotent sample conversations: one open thread with an unread
visitor reply, and one resolved thread. Running the task again refreshes those
demo messages instead of duplicating conversations.

> [!IMPORTANT]
> The inbox defaults to **development only**. Set `authorize_agent` before you
> deploy — see [Configure](#configure).

Ruby >= 3.2 · Rails >= 7.1, < 9 · Active Storage only if you want file attachments.

Installing with a coding agent? Point it at [AGENTS.md](AGENTS.md) — the same
steps in the order an agent needs them, plus the gates it tends to get wrong and
the things it should not do. It ships inside the gem, so
`cat "$(bundle show livechat)/AGENTS.md"` works from any app that bundles it.

## What you get

|               |                                                                          |
| ------------- | ------------------------------------------------------------------------ |
| **Widget**    | Chat bubble, expandable panel, drafts preserved, unread badges            |
| **Chat page** | The same chat as a page with a URL — for your nav and the reply email     |
| **Inbox**     | Open / resolved tabs, search across everything, who-worked-what column    |
| **Team**      | Any teammate answers any thread; every reply signed with its author       |
| **Email**     | Both directions — one per unread stretch, not one per message             |
| **Files**     | Images inline, documents as links. Served through the engine, never a blob URL |
| **Realtime**  | Polling by default (no Redis, no Action Cable). Push is opt-in            |
| **Threads**   | One per visitor — a conversation, not tickets. Writing again reopens it   |
| **Deps**      | None. Plain JS — no Tailwind, no Stimulus, no importmap, no build step    |
| **Auth**      | Lambdas over the raw request — Devise, Rails 8 auth, anything             |
| **i18n**      | 26 languages, RTL included                                               |
| **Turbo/CSP** | Turbo Drive and strict nonce-based CSP out of the box                     |

## Why a gem

|                        | `livechat`                     | Hosted chat SaaS            |
| ---------------------- | ------------------------------ | --------------------------- |
| Cost                   | Free, MIT                      | Per-seat, per-month         |
| Where conversations live | Your database                | The vendor's                |
| To deploy              | `bundle add livechat`          | A script tag, or a second app |
| Visitor identity       | Server-side, from your session | Whatever the visitor types  |
| Page weight            | One `<script>`, no CDN         | Third-party bundle          |
| Infrastructure         | None. Polling by default       | Theirs, or your own Redis + Cable |
| "Powered by" badge     | Never                          | Usually, until you pay      |

## How it works

1. Add `<%= livechat_tag %>` to your layout. A bubble appears bottom-right —
   or open the panel from any element with `data-livechat-open`, or
   `window.Livechat.open()`.
2. A visitor writes. The message lands in `livechat_conversations` in your
   database, and — if you configured it — in your team's email.
3. Your team answers at `/livechat`. Several people can work the same thread;
   resolve it when done. A visitor writing again reopens it.
4. The visitor sees the reply in the widget, or by email when they're gone.

Each visitor has one ongoing conversation. Resolving it marks the current
exchange as handled; the visitor can send another message at any time to
reopen that same thread, with the history intact. Different questions share
one open/resolved status.

**Realtime is polling, on purpose:** ~4s while the panel is open, ~30s in the
background, nothing at all for visitors who never wrote. No Action Cable, no
Redis, no infrastructure. At support-chat volume you will not notice; your ops
person will notice there is nothing new to run. Already running Action Cable
and want instant delivery? `config.action_cable = true` — polling stays the
fallback.

## The inbox

Open and resolved filters, unread badges, search (visitor name, email, and
everything anyone wrote), and a two-column desktop layout with the chat list on
the left and the selected thread on the right. Reply with Cmd/Ctrl+Enter,
resolve, reopen. The inbox keeps itself fresh while you watch — and never
reloads over a half-written reply or search.

| Desktop inbox | Mobile thread |
| --- | --- |
| ![The inbox: conversation list on the left and selected thread on the right](docs/screenshots/03-inbox.png) | ![The mobile thread view with reply composer](docs/screenshots/04-conversation.png) |

Every reply carries its author and time, and resolving is recorded in the
thread. Gated by `authorize_agent`.

## Configure

Everything is optional — a fresh install works with zero config. In
`config/initializers/livechat.rb`:

| Option | Default | What it does |
| --- | --- | --- |
| `authorize_agent` | development only | **Who can read the inbox.** Override before deploying |
| `base_controller_class` | `ActionController::Base` | Controller the inbox inherits — name your admin's and it adopts its layout, helpers and auth |
| `enabled` | everyone | Who sees the widget. `false` hides it and rejects posts |
| `current_user` | `nil` | Identify the visitor. Receives the request |
| `app_name` | Rails app name | Shown in the widget header |
| `greeting` | localized default | First message visitors see |
| `reply_time_text` | localized default | "We usually reply within a few hours" |
| `launcher_label` | localized default | Text on the bubble |
| `avatar_url` | `nil` | Customer-facing avatar in the widget header; URL or per-request callable |
| `accent_color` | `nil` | One hex restyles launcher, header, bubbles, send button |
| `show_launcher` | `true` | `false` hides the bubble — bring your own entry point |
| `allowed_embed_origins` | `[]` | Origins allowed to embed the widget on a page this app doesn't render |
| `visitor_label` | name, else email | How a visitor is labelled in the inbox |
| `agent_label` | name, else email | How an agent is labelled internally |
| `agent_display_name` | the full label | What **visitors** see — trim it or anonymise it |
| `mailer_from` | `nil` | Required for any email |
| `agent_emails` | `nil` | Who gets notified of new visitor messages |
| `on_visitor_message` | no-op | Runs after a visitor writes — Slack, etc. |
| `on_agent_message` | no-op | Runs after an agent replies |
| `attach_files` | `true` | File attachments (needs Active Storage) |
| `storage_service` | `nil` | Named Active Storage service for chat attachments |
| `max_attachments` | `5` | Per message |
| `max_attachment_size` | `10.megabytes` | Enforced server-side |
| `allowed_attachment_types` | `nil` (any) | Or an allowlist, e.g. `%w[image/png application/pdf]` |
| `action_cable` | `false` | Opt into push delivery |
| `action_cable_url` | `"/cable"` | Match your `mount ActionCable...` |
| `rate_limit` | `{ to: 30, within: 1.minute }` | Per-IP throttle (Rails 7.2+). `nil` disables |
| `chat_path` | `<mount_path>/chat` | The chat as a page. A path of your own, `false` for none, or a callable receiving the request — see [The chat as a page](#the-chat-as-a-page) |
| `mount_path` | `"/livechat"` | Keep in sync with `mount` in `routes.rb` |

A typical initializer:

```ruby
Livechat.configure do |config|
  config.current_user     = ->(request) { request.env["warden"]&.user }
  config.authorize_agent  = ->(request) { request.env["warden"]&.user&.admin? }
  config.mailer_from      = "chat@example.com"
  config.agent_emails     = -> { User.where(admin: true).pluck(:email) }
  config.reply_time_text  = "We usually reply within an hour."
  config.avatar_url       = "/support-avatar.png"
  config.accent_color     = "#7c3aed"
end
```

`avatar_url`, `greeting`, `reply_time_text`, `launcher_label`, `show_launcher`
and `accent_color` each take a callable receiving the request, so one app can
brand or word the widget per tenant — or per surface:

```ruby
config.avatar_url = ->(request) { request.env["current_account"]&.support_avatar_url }
```

Prefer a same-origin image. If the URL uses another host, allow that host in
your application's `img-src` Content Security Policy.

Gates receive the **raw request**, so they work with any auth:

```ruby
# Devise / Warden
config.current_user = ->(request) { request.env["warden"]&.user }

# Rails 8 built-in auth (bin/rails generate authentication)
config.current_user = lambda do |request|
  token = request.cookies["session_token"]
  Session.find_signed(token)&.user if token
end
```

<details>
<summary><b>Who visitors talk to</b></summary>

Replies are signed. What visitors see is up to you:

```ruby
config.agent_display_name = ->(label) { label.split.first }   # "Ada"
config.agent_display_name = ->(_label) { "Support team" }     # anonymous
```

</details>

<details>
<summary><b>Email, both directions</b></summary>

When a visitor writes and nobody has read it, the team gets one email — one per
unread stretch, not one per message. When an agent replies and the visitor is
away, the visitor gets one email (signed-in visitors automatically, guests once
they leave an address — the widget asks, gently).

Requires `mailer_from`; team notifications also need `agent_emails`. For
anything else, hook in:

```ruby
config.on_visitor_message = ->(message) { SlackNotifier.ping(message) }
```

</details>

<details>
<summary><b>File attachments</b></summary>

On by default wherever the app has Active Storage. If you don't already:

```bash
bin/rails active_storage:install && bin/rails db:migrate
```

Visitors get a paperclip in the composer; agents get a file field on the reply
form. Safe image formats render inline, other files as download links. Every file is served
through the engine's own route and gated the same way the chat is — an agent,
or the visitor who owns that conversation — so nothing leaks through a
guessable or long-lived blob URL. Responses are private and `no-store`; audio
supports byte ranges for playback and seeking.

Where Active Storage isn't installed, the widget quietly stays text-only.

Set `config.storage_service` to route chat uploads to a dedicated Active
Storage service from your app's `config/storage.yml`:

```ruby
config.storage_service = :livechat_uploads
```

</details>

## On a site this app doesn't render

Marketing sites are usually static and live on their own host, which is exactly
where people ask presales questions. The widget can go there too, with one tag:

```html
<script src="/livechat/embed.js" defer></script>
```

`embed.js` carries the config block the layout helper would have rendered and
pulls in the widget, so the static page never reproduces engine markup that a
future release might change. Add `?locale=de` for a translated site.

Two things have to be true.

**The mount path must be same-origin with that site.** The widget sends
`credentials: "same-origin"`, so a cross-origin script tag would load and then
quietly fail to carry the visitor's cookie. Proxy `/livechat/*` from the static
site through to Rails — one rule on a CDN, one `location` block in nginx — and
the browser sees a single origin.

**The embedding origin must be allowlisted**, because a static page cannot mint
a CSRF token:

```ruby
config.allowed_embed_origins = ["https://example.com"]
```

`Livechat.public_paths` lists the endpoints that need no Rails session — the
widget script, the embed bootstrap, the visitor API and attachments. If your app
touches the session on every request (a CSP nonce generator usually does), skip
them there, or every visitor who merely loads a page leaves with a cookie:

```ruby
config.content_security_policy_nonce_generator = lambda do |request|
  next if Livechat.public_paths.any? { |path| request.path.start_with?(path) }
  request.session[:csp_nonce] ||= SecureRandom.hex(16)
end
```

A request from a listed origin skips forgery protection. What makes that safe is
that `Origin` is set by the browser and cannot be forged by page script, so
listing an origin grants nothing to any other site; the exemption covers only
the widget's visitor endpoints and never the inbox; and a request with no
`Origin` header at all is never treated as embedded, so a non-browser client
gains nothing.

Marketing visitors usually want a different greeting from signed-in users, and
the same app serves both:

```ruby
config.greeting = lambda do |request|
  if request.origin == "https://example.com"
    "Questions before you buy? Ask away."
  else
    "Hi! How can we help?"
  end
end
```

A chat page of your own (`chat_path`) lives on the app's host, and usually
behind its sign-in, so the "open as a page" icon on the marketing site would
lead nowhere. `chat_path` takes a callable as well. Return `false` for the
marketing site to drop the icon there, or `nil` to serve the engine's page
through the same proxy:

```ruby
marketing = lambda do |request|
  request.headers["X-From-Marketing"] == "1" || request.origin == "https://example.com"
end
config.chat_path = ->(request) { marketing.call(request) ? false : "/support" }
```

Check both. A `<script src>` request such as `embed.js` carries no `Origin`, so
have the proxy stamp a header of its own. The reply email has no request at all;
the callable gets one rebuilt from the page the visitor last wrote from, which
carries that page's `Origin` but none of your headers. With both checks, a
marketing-site guest's email links back to the page they wrote from, and a
signed-in user's links to `/support`.

## Privacy, retention, and deletion

Livechat stores conversation identity and context, message bodies and
attribution, read/status timestamps, and optional attachments in the host
application. Captured page URLs are limited to HTTP(S) and stored without
credentials, query strings, or fragments. The engine does not send data to a
Livechat service, but configured notification emails and message hooks can send
message content, visitor context, and attachment filenames wherever the host
chooses.

Every authorized agent can read every conversation in this one shared inbox.
Visitors can read only the conversation resolved from their signed-in id or
guest cookie. Livechat does not provide tenant-isolated agent inboxes in 1.x;
do not use one mount for mutually isolated tenant support teams.

No record is deleted automatically. Delete one conversation (including its
messages), all conversations for a user, or resolved history past a host-chosen
cutoff explicitly:

```ruby
Livechat::Conversation.find(id).destroy!
Livechat::Conversation.where(visitor_id: user.id.to_s).find_each(&:destroy!)
Livechat::Conversation.purge_resolved(older_than: 90.days.ago)
```

Use `destroy!`, not `delete_all`, when attachments must follow Rails' Active
Storage lifecycle. Confirm object-storage jobs, replicas, backups, notification
emails, hook destinations, logs, and exports separately: deleting live database
rows cannot retract those copies. `allowed_attachment_types` is an upload
allowlist, not malware scanning; choose a restrictive list and storage policy
for your application. See [SECURITY.md](SECURITY.md) for the full boundary.

<details>
<summary><b>Realtime with Action Cable</b></summary>

Polling is the default and needs nothing from your app. If you already run
Action Cable, turn on push so a reply appears the instant it's sent:

```ruby
config.action_cable = true
config.action_cable_url = "/cable" # match your `mount ActionCable... => ...`
```

A new message nudges the widget and the inbox to refresh at once; polling stays
the fallback, so a dropped socket or a proxy that blocks WebSockets never means
a missed message. The widget speaks the Action Cable protocol over a plain
WebSocket — no `@rails/actioncable`, no build step — and only ever subscribes
to a stream the server signed for it. Under a strict CSP, allow the socket with
`connect-src 'self'`.

</details>

## Widget API

| | |
| --- | --- |
| `window.Livechat.open()` / `.close()` | `open("Hi, I need help with…")` prefills the box — never over a visitor's draft |
| `data-livechat-open` | Any element opens the panel on click |
| `data-livechat-message="…"` | Prefill from that element — great for contextual buttons |
| `data-livechat-badge-class="…"` | Classes for that element's unread badge, in place of the built-in style |
| `<%= livechat_button %>` | A plain, unstyled opener button |
| `<%= livechat_button("Ask about this order", message: "I need help with order ##{@order.id}") %>` | Open and prefill in one helper |
| `config.show_launcher = false` | Hide the bubble entirely |
| `<%= livechat_chat %>` | The chat filling an element of your page — see below |

While replies are unread, every `data-livechat-open` element carries a small
count badge — so hiding the launcher never hides the answer.

The badge has a plain red style of its own. To match your design system, name
your own classes on the opener; the built-in style then steps aside:

```erb
<button data-livechat-open data-livechat-badge-class="badge badge-error badge-xs ms-auto">
  Contact support
</button>
```

Contextual buttons are where a Rails app beats a generic support widget:

```erb
<%= livechat_button("Ask about this order",
      message: "I need help with order ##{@order.id}") %>

<%= livechat_button("Ask about this invoice",
      message: "I need help with invoice ##{@invoice.number}") %>

<button data-livechat-open
        data-livechat-message="I need help with project <%= @project.name %>">
  Contact support
</button>
```

## The chat as a page

The bubble is for asking from where you are. Some visitors want the chat
somewhere they can go back to — a Support link in your nav, a tab of its own,
the link in the reply email. That is `/livechat/chat`: the visitor's
conversation filling the window, the same thread the bubble opens.

```erb
<%= link_to "Support chat", Livechat.chat_path(locale: I18n.locale) %>
```

The engine's page doesn't run your app's locale switching, hence `locale:`.
The panel has an icon that opens it, passing the language along by itself.

**The URL is the same for everyone.** Like the widget, the page finds the
visitor's conversation from their signed-in id or guest cookie, never from
the URL, so a forwarded link shows a stranger their own empty chat and
nothing else. It also means the page shows a thread only to a browser that
already carries the visitor's identity: a signed-in session, or the guest
cookie of the browser they wrote from. The engine's page can't send anyone to
your sign-in, so a signed-out user who opens it sees an empty chat.

That is why the reply email's "Continue the conversation" link goes to the
chat page for guests, but to the last page they wrote from for signed-in
visitors — your page asks them to sign in, and the thread is there after. With
`chat_path` pointing at a page of your own (which can require sign-in), the
email links that page for everyone.

The engine's page is deliberately bare: your app name, the chat, nothing of
your layout. To have the chat inside your own layout and navigation, render
it in a page of yours and point `chat_path` there — the panel's icon and the
email follow, and `/livechat/chat` redirects to it:

```erb
<%# app/views/support/show.html.erb %>
<%= livechat_chat style: "height: 70vh" %>
```

```ruby
config.chat_path = "/support"   # or false: no chat page, no icon
```

`livechat_chat` is only the element; the `livechat_tag` already in your layout
fills it. Give it a height, or put it in something that has one. While it is on
the page the bubble stays away, and every `data-livechat-open` element there
moves focus into it.

Messages written on the chat page don't count as "the page they were on" for
your team — the inbox keeps showing the last page where they used the bubble.

## Compatibility and public API

The following are the model and integration contracts that 1.x will keep
stable under semantic versioning:

- `Livechat::Conversation`, including `STATUSES`, `TYPING_TTL`, its persisted
  fields, `messages`, `recent_first`, `for_visitor`, `claim!`, posting and
  read/status methods, `display_name`, and `purge_resolved`.
- `Livechat::Message`, including `AUTHOR_TYPES`, `EVENTS`, `MAX_BODY_LENGTH`,
  its persisted fields, optional `files`, documented scopes, author/read
  predicates, `public_label`, `attached_files`, and `preview`.
- `Livechat.configure`, `mount_livechat`, `livechat_tag`, `livechat_button`,
  `livechat_chat`, `Livechat.chat_path`, `window.Livechat.open/close`,
  `data-livechat-open`, and `data-livechat-message`.
- The chat page under the mount path (`chat`), including its `locale`
  parameter.
- The `embed.js` endpoint under the mount path, including its `locale`
  parameter. The markup it writes is private — embed the endpoint, not a copy
  of its output.
- `config.on_visitor_message` and `config.on_agent_message`, each called with
  the saved `Livechat::Message` documented by the initializer.

`Conversation` and `Message` are intentionally distinct and will not become a
generic `Post` during 1.x. Engine controllers, partials, CSS classes, generated
HTML, and widget implementation objects are private. Incompatible changes to
the public list above wait for a new major version; a deprecation normally
ships first.

### Upgrading to 1.5

Nothing to change. `config.chat_path` now also takes a callable receiving the
request, and `Livechat.chat_path` takes `request:` to resolve it in a nav link.

### Upgrading to 1.4

The chat page needs nothing. One optional migration gives
`livechat_messages` the foreign key fresh installs now create, so a bulk
`delete_all` on conversations can no longer leave their messages behind:

```bash
bin/rails generate livechat:foreign_key && bin/rails db:migrate
```

On PostgreSQL it goes in without blocking writes. It fails if messages
already point at a deleted conversation; the generator prints the query that
finds them.

### Upgrading from 0.x

There is no migration, initializer change, constant alias, or model rename.
Stored page URLs become query-free on the next visitor message, attachment
responses stay on the same engine URL but now stream privately instead of being
buffered, and Rails 9 is excluded until a compatible release is tested.

## Use cases

- SaaS apps: answer billing, onboarding and account questions from inside the app.
- Customer portals: let users ask about orders, invoices, documents or bookings.
- Marketplaces: keep buyer, seller and admin support tied to the current page.
- Internal tools: give non-technical teammates a direct line from admin screens.
- Course and member apps: handle access, lesson and subscription questions in context.

## What it doesn't do

No AI bots, no canned responses, no omnichannel (WhatsApp, Messenger…), no
visitor tracking, no "powered by" badge. If you need a support platform,
[Chatwoot](https://github.com/chatwoot/chatwoot) is excellent. If you need your
users to be able to reach you from inside your Rails app — this is a gem's
worth of exactly that.

## Development

```bash
bundle exec rake test
bundle exec rake test:system
bundle exec rubocop
```

## One family

Five Rails engines built on the same backbone, so adopting a second one is
mostly muscle memory:

| Gem | What it does |
| --- | --- |
| [testimonials](https://github.com/yshmarov/testimonials) | Testimonials, reviews and NPS — text and video, collected in your own app |
| [ideasbugs](https://github.com/yshmarov/ideasbugs) | In-app bug reports and feature requests, with a triage queue |
| **livechat** *(this gem)* | Live chat between your visitors and your agents, self-hosted |
| [product_tours](https://github.com/yshmarov/product_tours) | Product tours and video tutorials, shown in-app at the right moment |
| [i18n_proofreading](https://github.com/yshmarov/i18n_proofreading) | In-context translation fixes suggested by your own users |

They share the install shape (`generate <gem>:install`, mount, one initializer),
the same host hooks (`base_controller_class` to inherit your admin's controller,
`agent_layout` for just the shell), one dashboard design system — the same
two-pane layout, colour tokens and components in all five, scoped so it cannot
touch your own CSS — and migrations that follow your app's `primary_key_type`.

## Affiliation

An independent open-source Rails engine. Not affiliated with or endorsed by the company behind livechat.com.

## License

MIT.

## Rails edge and Ractors

Rails edge is tested alongside Rails 7.1–8.1. Experimental Ruby 4.0+ Ractor hosting
requires additional upstream dependencies and freezes configuration at startup.
See [the Ractor hosting guide](docs/ractors.md) for callbacks, requirements and checks.
