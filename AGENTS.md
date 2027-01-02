# AGENTS.md

Instructions for coding agents. Two audiences:

- **[Installing livechat into a Rails app](#installing-into-a-rails-app)** — you are working in a host app and were asked to add support chat, live chat, or an in-app inbox.
- **[Working on the gem itself](#working-on-the-gem-itself)** — you are working in this repository.

Requirements: Ruby >= 3.2, Rails >= 7.1 and < 9. Active Storage only for file attachments. **No Redis and no Action Cable** — the transport is polling unless you opt in.

If you are in a host app and this file is not in front of you, it ships inside the gem: `cat "$(bundle show livechat)/AGENTS.md"`.

---

## Installing into a Rails app

### 1. Install

```bash
bundle add livechat
bin/rails generate livechat:install
bin/rails db:migrate
```

The generator writes `config/initializers/livechat.rb`, one migration (`livechat_conversations`, `livechat_messages`), and `mount_livechat at: "/livechat"` into `config/routes.rb`. Read the initializer it wrote — every option is documented there in comments, and it is the source of truth over any summary of it, including this file.

Every `config.…` line below belongs inside the `Livechat.configure do |config|` block in that initializer. Uncomment and edit in place rather than appending a second `configure` block.

### 2. Wire the three things the generator cannot

**a. The widget tag.** Nothing appears until this is on the page:

```erb
<%# app/views/layouts/application.html.erb, before </body> %>
<%= livechat_tag %>
```

The helper is injected into ActionView by the engine — no include, no import, no asset pipeline entry. It renders the launcher bubble bottom-right.

**b. `authorize_agent` — do this before deploying.** The inbox at `/livechat` defaults to **development only**. It fails closed, so shipping without this is not an open inbox — it is a 403 reading "Forbidden. Set Livechat.config.authorize_agent to grant access."

```ruby
config.authorize_agent = ->(request) { request.env["warden"]&.user&.admin? }
```

**c. Visitor identity**, if the app has users. Without it every visitor is a cookie-tracked guest, and nobody in the inbox has a name.

```ruby
config.current_user  = ->(request) { request.env["warden"]&.user }
config.visitor_label = ->(user) { user.name }        # what the inbox shows
config.agent_label   = ->(user) { user.name }        # signed onto each reply
```

> **`current_user`, `enabled` and `authorize_agent` receive the raw `request`, not a controller.** Writing `->(request) { current_user }` is the most common mistake here — that method does not exist in this scope. Resolve the user *from the request*: Warden env, a signed cookie, `Current.user` if middleware already set it. Note the different shapes: `visitor_label` and `agent_label` receive the **user**, while `agent_display_name` receives the already-stored **label string**.

Rails 8 built-in auth:

```ruby
config.current_user = lambda do |request|
  token = request.cookies["session_token"]
  Session.find_signed(token)&.user if token
end
```

### 3. Verify

```bash
bin/rails routes | grep livechat     # engine mounted
bin/rails livechat:seed_demo         # optional sample conversations, idempotent
```

Then in the running app: load any page, confirm the bubble appears bottom-right, send a message, and answer it at `/livechat`.

### Opening the widget

| Way | How |
| --- | --- |
| The launcher bubble | On by default. `config.show_launcher = false` to remove it |
| Your own element | `<%= livechat_button %>`, any element with `data-livechat-open`, or a plain `<a href="#livechat">` |
| JavaScript | `window.Livechat.open()` |
| A page of its own | `/livechat/chat` — link it with `Livechat.chat_path(locale: I18n.locale)` |

A visitor has **one conversation**, not a queue of tickets — writing again reopens the same thread. Signed-in visitors keep it across devices (keyed by user id); guests are tracked by cookie.

**Analytics.** The widget dispatches a `livechat` event on `document`: `detail.action` is `"open"` or `"message"`, and `detail.first` is `true` on the message that starts a conversation. It never carries the text. Forward it to the host's own analytics; do not patch the widget or poll for it.

**The chat as a page.** `/livechat/chat` shows the visitor's conversation filling the window; the panel's icon and the reply email link to it. It names no conversation — it resolves the visitor exactly like the widget — so do not add an id or token to that URL. If the user wants it inside their own layout, render `<%= livechat_chat style: "height: 70vh" %>` in one of their pages (it is only the element; the layout's `livechat_tag` fills it) and set `config.chat_path = "/that/page"`. `config.chat_path = false` removes the page and the icon. On an app that also embeds the widget on a marketing site, make it a callable: the host's page is not served there. The reply email calls it with a request rebuilt from the visitor's last page (URL, host, `Origin`), so key the callable on `Origin` as well as on any header the proxy sets.

### Email notifications need two settings, not one

```ruby
config.mailer_from = "support@example.com"   # required, or nothing sends
config.agent_emails = ["team@example.com"]   # array, or a callable returning one
```

Setting `agent_emails` alone sends nothing: `mailer_from` is what switches email on (`Livechat.config.emails_enabled?` is `mailer_from.present?`). Notification is one email per unread stretch, not one per message.

### Realtime is opt-in

Polling is the default transport, on purpose — a host with no Action Cable works untouched. Turning on push requires the host to actually mount a cable:

```ruby
config.action_cable = true
config.action_cable_url = "/cable"   # keep in sync with the mount in routes.rb
```

Leave it off unless the app already has Action Cable working. Polling is not a degraded mode here.

### Attachments

`config.attach_files` is on by default but **silently inert without Active Storage** in the host app (`rails active_storage:install`) — the widget keeps working, just without a paperclip. Caps: `max_attachments` (5), `max_attachment_size` (10 MB), `allowed_attachment_types` (nil = any). Files are served through the engine at `/livechat/attachments/:id`, gated per request — never a public blob URL. Do not build your own blob links.

Every authorized agent can read every conversation in their desk; visitor reads
are scoped to the signed-in id or guest cookie. For a private desk per tenant,
set `config.tenant` (below). No retention job runs automatically. Hosts should schedule their own
cutoff and use the destroy lifecycle so messages and attachments follow it:

```ruby
Livechat::Conversation.purge_resolved(older_than: 90.days.ago)
```

For an account-erasure request, destroy that user's conversations with
`where(visitor_id: user.id.to_s).find_each(&:destroy!)`. Do not use
`delete_all` when attachments must be purged. Confirm storage jobs, backups,
email notifications and hook destinations separately. The content-type
allowlist is not malware scanning.

### Embedding on a static site

A marketing site that proxies the mount path through to Rails gets the widget from one tag:

```html
<script src="/livechat/embed.js" defer></script>
```

Add `?locale=de` for a translated page. Two requirements, and both are load-bearing:

1. **Same origin.** The widget sends `credentials: "same-origin"`, so a cross-origin `<script src>` loads and then silently fails to carry the visitor cookie. Proxy `/livechat/*` from the static site to Rails; do not point the tag at another host.
2. **`config.allowed_embed_origins = ["https://example.com"]`.** A static page cannot mint a CSRF token, so a request from a listed origin is exempted. Safe because `Origin` is browser-set and unforgeable by page script, it covers only the visitor endpoints, and a request with no `Origin` is never treated as embedded.

3. **A proxy that keeps the thread.** It forwards every method with bodies and query strings, passes cookies both ways (strip a `Domain` naming the Rails host), passes redirects through, and stamps a header of its own (`X-Livechat-Surface: website`). Keep the site's trailing-slash, locale and content-negotiation rewrites off `/livechat/*`. The README has a Cloudflare Pages Function that does all of it.

**Telling the surfaces apart.** Write one predicate, `header == "website" || request.origin == "https://example.com"`, and key `enabled`, `show_launcher`, `greeting`, `accent_color` and `chat_path` on it. Both checks are needed: `embed.js` is a `<script src>` request with no `Origin`, and the reply email's rebuilt request for `chat_path` has the page's `Origin` but no custom headers. Keying on `request.origin` alone silently leaves `embed.js` on the app's settings.

**Several sites.** There is no limit: list every origin in `allowed_embed_origins` (or return them from a callable), give each site its own proxy, and have each proxy send its own `X-Livechat-Surface` value to key per-site settings on. A guest is a separate visitor on each site, since the cookie is per origin. The inbox labels a thread with its site's host when that differs from the inbox's own, and filters the list by site, offering the inbox's own host plus every `allowed_embed_origins` entry (a callable is called with the inbox's request).

**Rate limiting behind the proxy.** The limiter keys on `request.remote_ip`. If the proxy's `X-Forwarded-For` is rewritten by a proxy in front of Rails (kamal-proxy without `forward_headers`), every embedded visitor shares the proxy's address. Tell the user; trusting forwarded headers is their security trade-off, not yours to flip.

**On the site itself.** Its CSP needs `script-src 'self'`, `connect-src 'self'` and `style-src 'unsafe-inline'` (the widget injects a `<style>`). Keep `/livechat/*` out of CDN "cache everything" rules. The one exception is the README's "Caching embed.js at the edge" recipe, which keys on the `livechat_vid` cookie's presence and is safe only on a site where nobody signs in. Tell the user their privacy notice now has to name the `livechat_vid` cookie and its lifetime (`guest_cookie_expires_in`), the proxy that carries messages, and a retention period that a scheduled `purge_resolved` actually enforces. If every visitor reaches Rails as the proxy, the README has a `config.rate_limit` `by:` recipe keyed on a proxy-signed header.

**Local development.** `hugo server` and `astro dev` cannot proxy, so `embed.js` is a 404 there. Run a small proxy (or the edge function under Node, which needs `duplex: "half"` to stream bodies) in front of the dev server, and allowlist its `localhost` origin in development.

### A desk per tenant

`config.tenant` is `nil` by default: one shared desk, as in 1.10. With a resolver set:

- Run `bin/rails generate livechat:tenant && bin/rails db:migrate` on an install from before 1.11.
- A blank key is turned away (403). Return a constant such as `"global"` for a shared desk.
- Backfill old threads: `Livechat::Conversation.where(tenant: nil).update_all(tenant: "global")`.
- Host code goes through `Livechat.for(record)` or `for_tenant(key)`; `find_visitor` must return nil outside the tenant; email links carry no tenant.
- `Current.organization` set in a controller isn't set on `/livechat/*`. For tenants in the URL path, use the README's "Tenants in the URL path" recipe.

### Do not

- **Do not copy the widget JavaScript into `app/javascript`, or add a `<script>` tag for it.** `livechat_tag` renders what is needed (on a page Rails does not render, use `embed.js` above — still not a copy), and the engine serves the code with a content fingerprint. There is no build step and nothing for esbuild/importmap/Tailwind to know about.
- **Do not rebuild the inbox, and do not edit views inside the gem.** To put it inside an admin you already have, set `config.base_controller_class = "Admin::BaseController"` — it inherits that controller's layout, helpers, authentication and request context. For the shell alone, `config.agent_layout = "admin/application"`. Both work with nothing else wired up: the inbox's own assets are declared by its views, not the layout.
- **Do not add an Action Cable mount to "make chat realtime"** unless you also set `config.action_cable = true`. Polling is the default and is not broken.
- **Do not set config outside the initializer.** `rate_limit` in particular is read when the controller class loads; assigning config per-request mutates it process-wide.
- **Do not expose attachments by blob URL** — the engine's gated route exists so a leaked signed URL cannot hand over a customer's file.

### Configuration worth knowing

Everything is optional; a fresh install works with zero config. Full list with comments is in the generated initializer.

| Option | Default | Note |
| --- | --- | --- |
| `authorize_agent` | development only | **Who can read the inbox. Set before deploying.** |
| `base_controller_class` | `ActionController::Base` | Controller the inbox inherits. Name your admin's and it adopts that layout, helpers, authentication and request context. Public endpoints never inherit it. |
| `enabled` | everyone | Per-request gate for the widget and its endpoints |
| `current_user` | `nil` | Receives the request; nil means guest-by-cookie |
| `find_visitor` | `nil` (off) | Receives an id String, returns the user or nil. Lets an agent write first from `Livechat.new_conversation_path(user)` |
| `visitor_label`, `agent_label` | name/email/to_s | Receive the user |
| `agent_display_name` | the label unchanged | Receives the label; return "Support team" to keep agents anonymous |
| `app_name`, `greeting`, `reply_time_text`, `launcher_label` | localized defaults | Widget copy. All but `app_name` also take a callable receiving the request |
| `greeter` | `nil` | Name of the person who answers, in the header ("Ada from Your App") and above the greeting. String or callable. Ask the user for it, never invent one |
| `avatar_url`, `accent_color` | `nil` | Header avatar (URL or callable) and brand hex (also callable) |
| `show_launcher` | `true` | `false` = open only from your own elements. Also takes a callable |
| `allowed_embed_origins` | `[]` | Origins that may embed the widget on a page this app does not render |
| `mailer_from` | `nil` | **Required for any email at all** |
| `agent_emails` | `nil` | Array or callable; a one-argument callable receives the conversation |
| `tenant` | `nil` | Receives the request, returns an opaque tenant key. Scopes threads, inbox, poll, cable and attachments; a blank key gets 403. `authorize_agent` must still check the agent belongs to that tenant |
| `mailer_layout` | `nil` | A host layout; the visitor's reply email gains an HTML part inside it. The team's stays plain text |
| `attach_files` | `true` | Needs Active Storage; inert without it |
| `guest_email_required` | `false` | `true`: a guest's first message needs an `email`, or it is a 422 with `email_required: true`; later messages never do |
| `guest_attachments` | `true` | `false`: only signed-in visitors attach files or record audio; a guest's upload is a 422 |
| `storage_service` | app default | A `storage.yml` key for a dedicated bucket |
| `max_attachments`, `max_attachment_size` | `5`, `10.megabytes` | Enforced server-side |
| `allowed_attachment_types` | `nil` | Content-type allowlist |
| `action_cable`, `action_cable_url` | `false`, `"/cable"` | Opt-in push |
| `rate_limit` | `{ to: 30, within: 60 }` | Rails 7.2+; ignored on 7.1. `nil` disables |
| `guest_conversations_per_day` | `nil` | New guest conversations per address per day, in `Rails.cache`. Off when `nil`/`false` |
| `chat_path` | `<mount_path>/chat` | The chat as a page; a path of the host's own page rendering `livechat_chat`, `false`, or a callable receiving the request |
| `guest_cookie_expires_in` | `nil` (20 years) | Guest cookie lifetime from the latest message; match it to the retention you state |
| `show_seen_to_visitors` | `false` | Visitors see "Seen" once an agent read their message. Agents always see the visitor's side |
| `mount_path` | `"/livechat"` | Keep in sync with `mount_livechat at:` |
| `on_visitor_message`, `on_agent_message` | no-ops | Run inline after save — Slack, Noticed, push |

Turbo Drive, strict nonce-based CSP and Trusted Types (`require-trusted-types-for 'script'`) work out of the box on pages the app renders; `embed.js` needs Trusted Types off on the static site. 27 locales ship with the gem, RTL included.

### Common failure modes

| Symptom | Cause |
| --- | --- |
| `NameError` for one of your own helpers in the inbox | `isolate_namespace` scopes `helper` to the engine. Use `config.base_controller_class` so the inbox inherits your helpers, rather than `agent_layout` alone. |
| `NotNullViolation` attaching a file on a uuid-keyed app | The tables were generated bigint. Set `primary_key_type` in `config.generators` before installing, or migrate them to uuid. |
| `livechat:foreign_key` migration fails on an existing key | It is an upgrade generator for installs made before the key existed; a fresh install already has it |
| `livechat:foreign_key` migration fails validating the key | Messages point at a deleted conversation. Find them with `Livechat::Message.where.not(conversation_id: Livechat::Conversation.select(:id))` |
| `/livechat` returns 403 "Set Livechat.config.authorize_agent to grant access" | Exactly what it says: still at the development-only default |
| No bubble on the page | `livechat_tag` missing from the rendered layout, `config.enabled` false, or `show_launcher = false` with no opener of your own |
| The chat is white in the app's dark mode, or the reverse | The widget follows the page's CSS `color-scheme`, and the system if there is none. Declare it with the theme: `.dark { color-scheme: dark }`, and `light` for the light theme |
| No notification emails | `mailer_from` not set — `agent_emails` alone does nothing |
| Messages only appear on refresh | Expected: polling is the default. `config.action_cable = true` (with `/cable` mounted) for push |
| No attachment button | Active Storage not installed, `attach_files = false`, or a guest with `guest_attachments = false` |
| No microphone button | As above, or the page's `Permissions-Policy` forbids the microphone, or it is not served over HTTPS |
| `livechat_chat` renders an empty box | `livechat_tag` is not in the layout — the helper is only the element the widget fills |
| The chat in a page is stuck at 420px tall | Its element has no height, so the minimum applies. Give it one (`style: "height: 70vh"`) or a container that has one |
| `undefined local variable current_user` in the initializer | A gate lambda treated its argument as a controller. It is a `request` |
| Widget loads on a static site but every message 422s | The embedding origin is not in `allowed_embed_origins`. A static page has no CSRF token |
| Widget on a static site never finds its thread | It is pointed at another origin. The widget sends `credentials: "same-origin"` — proxy the mount path instead of linking across hosts |
| A guest's thread is gone after their first message on a static site | The proxy drops `Set-Cookie`, or keeps a `Domain` naming the Rails host |
| The static site shows the app's greeting, colour or no bubble | The surface check keys on `request.origin` alone. `embed.js` has none; have the proxy stamp a header and check it too |
| The static site's chat is in another language than the page | `embed.js` without `?locale=` follows the visitor's browser. Add `?locale=` with the page's language |
| The bubble appears unstyled on the static site | The site's CSP blocks the widget's injected `<style>`; add `style-src 'unsafe-inline'` |
| No bubble on the static site in development | The site's dev server cannot proxy, so `embed.js` is a 404. Put a proxy in front of it |
| Visitors on the static site are rate-limited together | Rails sees the proxy's address. See rate limiting behind the proxy above |

---

## One family

`testimonials`, `ideasbugs`, `product_tours`, `i18n_proofreading` are the sibling engines. Same install shape, same host hooks (`base_controller_class`, `agent_layout`), same scoped dashboard CSS, same `primary_key_type`-aware migrations — so what you learn here transfers.

## Working on the gem itself

The development toolchain is pinned to Ruby 4.0.5 in `mise.toml`. Do not use
macOS's `/usr/bin/ruby`. In shells, hooks, or automation where mise activation
is uncertain, explicitly prepend the configured Ruby, for example
`PATH="$(mise where ruby)/bin:$PATH" bundle exec rake test`.

```bash
bundle exec rake test            # minitest, dummy app under test/dummy
bundle exec rake test:system     # real headless-Chrome visitor/agent loop
bundle exec rubocop              # must be clean
BUNDLE_GEMFILE=gemfiles/rails_7.1.gemfile bundle exec rake test   # 7.1, 7.2, 8.0, 8.1 in gemfiles/
```

Layout: `app/` controllers, models, inbox views, mailer · `lib/livechat/` config, widget JS/CSS, seeds, engine, channels · `lib/generators/livechat/install/` the one generator · `config/locales/` 27 locales · `test/` minitest, `test/dummy` the host app.

Conventions this codebase holds to — follow them rather than the first thing that works:

- **Polling is the baseline, Action Cable is opt-in.** Nothing may require a cable to be mounted. The channel lives under `lib/` and is required only when `ActionCable` is defined, so eager-loading an app without it cannot fail.
- **Active Storage is optional at runtime.** Attachment code checks for it rather than assuming it; an app without Active Storage gets a working widget, not an exception.
- **The widget is plain ES5-style JS served by the engine**, no build step, no framework, config read from a JSON block so a Turbo visit re-reads the current page's settings.
- **Visitor scoping is never by conversation id.** The widget's endpoints resolve the thread from the signed-in id or the guest cookie, so no id in a request can address someone else's conversation. Keep it that way.
- **The dummy app pins `config.active_job.queue_adapter = :test`.** Do not remove it or let it drift back to the `:async` default. Attaching a file enqueues Active Storage's analysis job, and `:async` runs it on a background thread that checks out its own connection — writes no test transaction covers, landing in the middle of whatever runs next. That is a suite that fails order-dependently in a test which never created a row, and it is miserable to trace back.
- **`lib/livechat/dashboard.css` is half shared.** Everything above the `GEM-SPECIFIC` banner is the design system all five gems in the family ship — the same tokens, the same `.page-head`/`.tabs`/`.filters`/`.card`/`.badge`/`button`/`.status-switch`, the same `.dashboard-shell` + `.record-row` + `.detail-panel` two-pane dashboard — identical in every repo apart from the `lvc` prefix. Diff it against a sibling before changing it, and carry the change to the other four. Anything only this gem has goes below the banner. New dashboard markup reuses the shared class names rather than inventing a domain-specific one.
- Every user-facing change bumps `lib/livechat/version.rb` and adds a `CHANGELOG.md` entry that says what it costs, not only what it adds.
- Commit messages are prose that explains the tradeoff — read `git log` before writing one.
