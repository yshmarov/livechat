# Changelog

## 1.17.1 - 2027-01-02

- The chat's send button is dimmed until there is a message or a file to send,
  and the email row's save button until there is an address. Pressing send while
  it is dimmed moves the cursor to the message box.

## 1.17.0 - 2027-01-02

- `config.launcher_greeting = "Hi! Do you have a question?"` shows that line
  beside the launcher, with the name and avatar from the chat's header. Pressing
  it opens the chat. It takes a callable, like the other texts.
- It shows on computers only, and only to someone with no conversation yet.
  Closing it, or opening the chat, ends it for that browser session. It sends no
  request, and nothing is stored before the visitor presses something.
- The `livechat` event says `from: "greeting"` when the chat was opened that way,
  so you can see whether the greeting earns its place.
- While the chat is open, the launcher shows an X instead of the chat icon, and
  its name for screen readers is "Close". Pressing it always closed the chat, but
  nothing said so.
- Costs: the greeting is off by default. When it is on, it covers a corner of
  every page until the visitor closes it.

## 1.16.0 - 2027-01-02

- `config.greeter = "Ada"` puts a person in the chat: the header reads "Ada from
  Your App" and the greeting comes from Ada instead of "Support". With a photo in
  `avatar_url`, visitors see who they are writing to. It takes a callable, so one
  surface can show a person and another the app.
- `config.guest_email_required = true` asks visitors who are not signed in for an
  email address with their first message. The field sits in the message box,
  under the text. Pressing Enter without an address moves the cursor there, says
  that nothing was sent yet, and keeps the text. The chat then shows the address
  back, so that a typo can be seen. The server refuses a first message without
  an address. Later messages and signed-in visitors are never asked.
- Fixed: an error covered the end of the last message, and its red was hard to
  read on the dark theme.
- Fixed: a person whose browser filled the hidden spam trap field saw their
  message disappear. The chat now keeps the text and says it could not send, and
  the next press goes through. Password managers are told to leave the field alone.
- Costs: none by default. Name a greeter who really answers. Replies still carry
  their own author's name, so set `agent_display_name` if the two should match.
  In five languages the header is "Ada, Your App", because the word for "from"
  changes with the app's name. With `guest_email_required` on, you lose the
  visitors who will not leave an address, and the address is not verified. The
  chat promises a reply by email, so set `mailer_from` too. A conversation that
  began without an address goes on as before.

## 1.15.0 - 2027-01-01

- The page can count what the chat brings in. The widget sends a `livechat`
  event on `document` when a visitor opens the chat and when a message is
  saved, and says whether that message started the conversation. It never
  carries what they wrote. See "Counting what the chat brings in" in the README.
- The chat speaks the visitor's language throughout. Errors such as "Too many
  messages" came in the app's default locale. The reply email was in the
  agent's, with an English body whatever the locale. Times in the chat followed
  the browser. Your `on_visitor_message` hook and the team's email stay in the
  app's locale.
- `embed.js` without `?locale=` follows the visitor's browser, if your app has
  that language. `?locale=fr-CA` now finds `fr`.
- Translated: the recording and "is typing" texts, English until now in up to
  25 of the 27 languages.
- Costs: a site that embeds without `?locale=` may now show the chat in another
  language than its page. Add `?locale=` with the page's language. If you cache
  `embed.js` at the edge, do that first, or update the function from the README:
  a shared copy would otherwise reach visitors in the wrong language. The reply
  email no longer counts its messages in the first line, because a count needs
  plural rules that many languages lack in a plain Rails app.

## 1.14.0 - 2027-01-01

- `config.guest_attachments = false` keeps files and voice messages for
  signed-in visitors. A guest gets no paperclip and no microphone, and an upload
  they send anyway is refused with a 422. Agents can still send files to guests.
- Fixed: the widget showed the microphone button where recording could only
  fail: in a browser without recording support, and on a page whose
  `Permissions-Policy` forbids the microphone. It is now hidden there. The
  inbox respects the policy too.
- Costs: none by default, since guests may still attach files unless you turn it
  off. The `microphone_unsupported` translations are gone, as nothing shows
  them any more.

## 1.13.6 - 2026-12-31

- Fixed: the widget was light or dark as the visitor's system is, even on a
  page with its own theme switch, so an app set to dark could show a white
  chat. It now follows the page's CSS `color-scheme`, which daisyUI declares
  with each theme. A page that declares nothing, or `light dark`, still follows
  the system. A switch that changes an attribute or class on `<html>` applies
  at once; one on `<body>` applies on the next page.
- Scrollbars and the audio player in the chat match its theme.
- Costs: a page that declares only `color-scheme: light` now gets a light
  widget for visitors whose system is dark, where it was dark before. A theme
  switch that only toggles a class has to declare `color-scheme` too. The
  inbox still follows the system.

## 1.13.5 - 2026-12-18

- Fixed: when a visitor moved to another page with the chat open, the panel
  reopened with the word "undefined" where its expand and open-page buttons
  show their icons. The panel is rebuilt there before the widget script has
  finished loading, and the icons were values it had not reached yet.
- The widget and the inbox draw their icons as elements instead of setting
  `innerHTML`, so pages that enforce Trusted Types
  (`require-trusted-types-for 'script'`) run them, and pages that only report
  them no longer get reports from livechat. The icons look the same.
  `embed.js` still needs Trusted Types left off the static site.
- Costs: none.

## 1.13.4 - 2026-12-17

- Fixed: the chat did not work in an app that keys its tables with uuids
  (`primary_key_type: :uuid`), although the install generator supports it. The
  engine read the order of messages from their ids, and uuids have none, so
  threads came out shuffled, new messages and replies often never appeared
  until a reload, the inbox list did not refresh, and a visitor's burst of
  messages could send several emails instead of one. With uuids, messages are
  now ordered by when they were written. The queries of apps with integer ids
  are in the same order as before.
- `latest` in `GET inbox/token` also carries `at`, when that message was
  written.
- Costs: none with integer ids. With uuids, a poll for newer messages looks back
  five seconds, because servers' clocks disagree a little, so it can repeat a
  message. The widget and the inbox skip repeats; a client of your own has to
  drop the ids it already has. No migration.

## 1.13.3 - 2026-12-17

- Fixed: every inbox page raised `undefined method 'livechat_inbox_config'`
  in an app that sets `config.base_controller_class` to its own controller.
  Broken since 1.13.0. Rails only includes an engine's helpers by itself under
  `ActionController::Base`, so the inbox now names its helper.
- Fixed: the inbox was drawn twice when its script ran again on a page already
  drawn, as happens when Turbo Drive restores one from its cache.
- Costs: none.

## 1.13.2 - 2026-12-11

- Fixed: on Rails main, `ractorize!` failed at boot for an app with an
  `enum` on any model, raising `Ractor::IsolationError` ("cannot make a
  shareable Proc because the outer variable 'validate' may be reassigned").
  Rails main now wraps each attribute decorator in another object, and the
  Ractor bridge only recognised a bare Proc; it now follows the wrapper down
  to it. Released Rails versions were never affected.
- Costs: none. Apps that never call `ractorize!` run no new code.

## 1.13.1 - 2026-12-11

- Fixed: every `livechat:` rake task ran its body twice per call, because the
  engine loaded its task file a second time on top of the copy Rails already
  loads from an engine's `lib/tasks`. `livechat:digest_guest_tokens` printed
  its summary twice (its second pass found nothing left to convert), and
  `livechat:seed_demo` seeded twice.

## 1.13.0 - 2026-12-11

- The inbox is a JSON API under `<mount_path>/inbox/`: the list (with counts,
  unread badges, sites and paging), a thread, polling for new messages, reply,
  resolve, reopen, typing, and writing first to a visitor. It is gated by
  `authorize_agent` and scoped to the request's tenant. Writes take the CSRF
  token as an `X-CSRF-Token` header. Failures are JSON: 422 with `errors`, and
  404 for a thread outside the request's tenant. It is public API, documented
  in the README: fields may be added within 1.x, never removed or renamed. It
  is also the contract a port of the server to another framework implements.
- The inbox pages are now drawn in the browser by `dashboard.js` from that API.
  They look and behave as before, at the same URLs (`/livechat`,
  `?conversation_id=`, `/livechat/:id`, `/livechat/new?visitor_id=`), with
  three differences:
  - Opening a thread, searching and changing tabs happen in place, and Back
    and Forward walk through them.
  - The list refreshes in place instead of reloading the page.
  - A rejected reply keeps its draft and shows why above the box.
  - When the session or its CSRF token has expired, the page reloads once
    (never in a loop) instead of failing quietly. A link to a thread that no
    longer exists shows the list.
- The inbox now needs JavaScript. The no-JS fallbacks (the plain Search
  button and file field, and replying or resolving by form post) are gone.
- Removed: the form and poll endpoints the old pages used, all private:
  `POST <mount_path>` (writing first), `POST /:id/messages`, `/:id/resolve`,
  `/:id/reopen`, `/:id/typing`, and `GET /poll` and `/:id/poll`. Use the
  JSON API above, or `Conversation#reply_by!`, `#resolve_by!` and `#reopen_by!`
  from Ruby.
- Inbox message JSON gains `created_at` (ISO 8601), and system messages gain
  `event` and `agent`.
- The recorder button only appears where the browser can record, instead of
  explaining that it cannot when clicked.
- Web addresses (`https://…`, `www.…`) and emails in messages are links, in
  the widget and the inbox. They open in a new tab. Trailing punctuation and
  unmatched brackets stay outside the link. Messages are still never rendered
  as HTML.
- "Seen" marks: under the agent's latest reply once the visitor has read it,
  in the inbox. Visitors can get the same mark under their own latest message
  once an agent has read it, with `config.show_seen_to_visitors = true`; it is
  off by default, so reading a chat now and answering later does not look like
  ignoring it. The widget poll (null while that is off) and the inbox thread
  JSON gain `seen_through`. With Action Cable on, a read
  nudges the conversation's stream so the mark appears at once.
- The inbox tab title counts unread visitor messages, "(3) LiveChat", on every
  inbox page, and an opt-in **Desktop notifications** box raises a browser
  notification for a new visitor message while the tab is in the background.
  `GET inbox/token` gains `unread` and `latest`. The token poll now also runs
  in a background tab, every 15 seconds.
- A link to `#livechat` opens the widget's panel: in place on the same page,
  or on arrival from another page. The hash is removed afterwards.
- Fixed: a reply that reached the widget between its polls could be skipped
  for good when the visitor sent a message before the next poll. The widget
  now fetches everything after the last message it shows, as the inbox does.
- Guest tokens are stored as a SHA-256 digest (`sha256:<hex>`), not as the
  raw `livechat_vid` cookie value, so a database copy or backup can no longer
  be replayed as a guest's cookie. Lookups (`for_visitor`, `claim!`, attachment
  downloads) hash the cookie before comparing; threads that still hold a raw
  token keep working until you convert them with `bin/rails
  livechat:digest_guest_tokens`. A cookie that itself starts with `sha256:` is
  treated as no cookie. No schema change: the column already fits 71 characters.
- `config.guest_conversations_per_day` (off by default) caps how many NEW
  conversations one address may start per day, counted in `Rails.cache` and
  keyed on `rate_limit`'s `by:` when set, else the request IP. Over the cap, a
  guest gets the usual 429 "too many messages" answer. Replies and signed-in
  visitors are not counted. It stays off unless set, because behind a proxy
  that hides visitor IPs every guest would share one count.
- Costs: `Livechat::Conversation#visitor_token` now returns the digest, so
  host code that compared it with a cookie must call
  `Livechat::Conversation.for_visitor` or `guest_token_matches?`. Until the
  rake task has run, a raw token is still accepted from its owner's cookie.
  The cap needs a cache store shared by your processes; with a null store
  nothing is counted, and per-process memory stores count per process. Once
  it is on, guests behind one shared address (an office, a proxy that hides
  visitors) share one count: set `rate_limit`'s `by:` as the README describes.

## 1.12.0 - 2026-12-11

- The widget's message and email forms carry a honeypot: a field hidden from
  people and screen readers (off-screen, `aria-hidden`, out of the tab order).
  A guest request that fills it gets the usual success response and is
  dropped: no conversation, no cookie, no hook, no email. Signed-in visitors
  are not checked.
- Costs: nothing for visitors, and no new dependency. It stops bots that fill
  every form field, not one that posts to the endpoints directly; the rate
  limit is still the only defence against that. A form filler that writes
  into a hidden `website` field would lose a guest's message without an
  error; the field sets `autocomplete="off"` to make that less likely, and
  each dropped request is logged at info level.

## 1.11.0 - 2026-12-10

- `config.tenant` gives each tenant a private desk from one mount. It
  receives the request and returns an opaque key (a GlobalID is the
  convention); conversations are stamped with it, and visitors, the inbox, its
  poll, its Action Cable stream and attachment downloads stay within the
  request's tenant. nil, the default, is the single shared desk as before.
  `has_livechat` gives a host model its conversations; `agent_emails` may take
  the conversation to email that tenant's team. `bin/rails generate
  livechat:tenant` adds the column to an existing install.
- With a resolver set, a request it returns nothing for fails closed: no
  widget, and 403 from the widget's endpoints, the inbox and attachments,
  never the threads without a tenant. `has_livechat` and `Livechat.for` find
  nothing for an unsaved record or a blank key. `agent_emails` also takes
  objects defining `#call`, with or without the conversation. The
  `livechat:tenant` migration is idempotent, and concurrent on PostgreSQL.
- Costs: one nullable column and index, needed only once `config.tenant` is
  set; without it the engine skips the column, and setting a tenant without
  migrating raises rather than serving an unscoped inbox. The resolver runs
  once on every widget and inbox request, and its answer is kept for the rest
  of that request, so set what it reads before anything calls
  `Livechat.enabled?` or `Livechat.agent?`. Picking the desk is not
  authorization: a host that sets `tenant` must also make `authorize_agent`
  check that the agent belongs to it. Threads from before the upgrade have no
  tenant and appear in no tenant's inbox until the host moves them:
  `Livechat::Conversation.where(tenant: nil).update_all(tenant: "global")`.
- Dashboard text and badge colours reach 4.5:1 contrast in light and dark
  mode. Light mode: muted text is darker (`#5f6673`), and so are the
  success (`#15803d`) and warning (`#b45309`) fills behind white badge text.
  Dark mode: the accent and status colours are lighter (`#60a5fa`, `#4ade80`,
  `#fbbf24`, `#f87171`, `#9aa2ab`) and the text on them is dark, because the
  same colours are also links and labels on the dark surface, and no single
  shade passes in both places. Links inside running text are underlined.
- The widget's dark mode keeps white text on a `#2563eb` accent (it was
  `#3b82f6`, 3.7:1), and the header subtitle no longer fades to 85%.
- `config.accent_color` picks white or dark text by the WCAG contrast
  ratio instead of a brightness estimate. The launcher's accessible name
  includes the unread count it shows ("Chat with us, 2 unread messages").
  The inbox layout sets `lang`, and the standalone chat page has a `main`
  landmark.
- Costs: the dark dashboard looks different. Primary buttons, the active
  tab and badges are light with dark text where they were saturated with
  white text. Badge text now comes from a new `--lvc-on-fill` property
  (white in light mode, `#111418` in dark); a host that restyles badges
  through the `--lvc-*` properties should set it too.
- Costs: a host whose `accent_color` is a mid-tone, such as `#3b82f6` or
  an amber, now gets dark text on it instead of white. Dark text is the
  one of the two that passes on those colours.

## 1.10.0 - 2026-12-07

- `Livechat::Conversation#reply_by!(agent, body:)` sends a reply the way the
  inbox does: attributed to the agent, emailed to the visitor, and marking
  what the visitor wrote before it read. An admin panel, a console or a job
  can now answer a conversation without copying the inbox controller's steps,
  and without skipping the visitor's email. The inbox uses it too.
  `Livechat.agent_label_for(agent)` is the name such a reply is signed with,
  for passing to `resolve_by!` and `reopen_by!`.
- Costs: an inbox reply now also marks the visitor's earlier messages read,
  which only matters when a visitor wrote between the agent opening the
  thread and sending; their reply answers it. `reply_by!` sends mail, so call
  it outside a database transaction.

## 1.9.0 - 2026-12-05

- `config.mailer_layout` sends the visitor's reply email as HTML too, inside
  a layout of the host's, so it can look like the rest of the host's customer
  email. The plain-text part is unchanged, and the team's email stays plain
  text: it is an internal nudge.
- Costs: off until a host sets it. Once set, every reply email renders a
  second template inside the host's layout, which then has to work without a
  request and with only the helpers Action Mailer gives it. Messages are
  escaped and only the chat link is a link, so a URL a visitor or agent typed
  stays text. Like the text part, the HTML copy is English apart from the link.

## 1.8.1 - 2026-12-03

- Add Slovenian text for the support widget, inbox, and emails. Translate the
  recording controls, microphone messages, and widget typing indicator in 12
  more languages. Hosts can use the locales through Rails I18n with no setup
  changes.

- The inbox list filters by site: a select above the search offers the
  inbox's own host and every site in `allowed_embed_origins`, and the tabs,
  pager and rows keep the choice. It appears only once the widget is embedded
  somewhere besides the app, so a single-surface inbox is unchanged.
- Costs: one more `LIKE` on `page_url` per list load while a site is picked,
  over each scheme with and without `www.`, unindexed like search.
  `allowed_embed_origins` is now resolved on every inbox load too. A callable
  that queries the database costs that query there, and one that can only
  answer from a visitor's `Origin` returns nothing, which hides the filter.
  Two new strings in every locale.
- The README's embedding guide shows how to cache `embed.js` at the edge on a
  site where nobody signs in. The cache is keyed on the site, the locale and
  whether the browser has written before, which is everything that varies there.
  Rails then sees about one `embed.js` request a minute per data center
  instead of one per page view.
- Costs: none in the gem; nothing about `embed.js` changed. The recipe trades
  up to a minute of staleness after a settings change or deploy, and it is
  wrong on a site where anyone signs in unless their cookie skips the cache.

## 1.8.0 - 2026-12-01

- Agents can write first. With `config.find_visitor` set, the inbox's
  `/new?visitor_id=…` page (`Livechat.new_conversation_path(user)`) opens a
  signed-in user's thread, or a composer when they have none; the first
  message starts the thread. The user sees it in the widget with the unread
  badge, and gets the reply email if they have an address, worded "sent you a
  message" rather than "replied".
- A guest who signs in while their account already has a thread no longer
  ends up with two, the newer hiding the older: the guest thread's messages
  move into the account's thread, which reopens if the guest's was open and
  takes the guest's email, page and locale where its own are blank.
- Costs: off until a host sets `find_visitor`. Once set, any agent can email
  any user that lookup returns, including people who never wrote, so the
  lookup is where a host keeps banned or no-contact accounts out. Guests can't
  be written to. Claiming now costs one `exists?` query per widget request
  from a signed-in visitor with a guest cookie, where it was one `UPDATE`. The
  merge rewrites `conversation_id` on the guest's messages, so a host holding
  message-to-conversation references outside the gem sees them move.

- The inbox names the site a thread came from: the host of the page the
  visitor last wrote from, in the list row and under the name in the thread.
  It shows only when that host differs from the one the inbox is served on,
  so an app with no embedded sites looks exactly as before. The host only,
  never the page path.
- The README's embedding guide covers running the widget on several sites:
  one origin each in `allowed_embed_origins`, a proxy and a surface header per
  site, and a guest being a separate visitor on each.
- Costs of the site label: no extra queries; it is parsed from `page_url`,
  which every conversation row already loads. An inbox served on a host of its
  own (an admin subdomain, say) labels every thread, the app's included. A
  thread an agent started, with no visitor page behind it, has no label.

## 1.7.0 - 2026-11-30

- `config.guest_cookie_expires_in` sets how long a guest's `livechat_vid`
  cookie lives, counted from their latest message: the cookie is now set again
  every time a guest writes. A host that deletes resolved threads after a year
  no longer hands out a 20-year cookie for them.
- The README's embedding guide adds what the site itself needs: its CSP
  (`style-src 'unsafe-inline'` for the widget's injected stylesheet), keeping
  `/livechat/*` out of CDN caching, what a privacy notice has to say, and a
  `config.rate_limit` `by:` recipe for a proxy that hides visitors' addresses.
- The panel's header icons (expand, open as a page) no longer collapse to
  nothing on a site with Tailwind's preflight or a similar reset. Its
  `svg { max-width: 100% }` left an icon in a squeezed header button no
  minimum width; the widget's own styles now opt its icons out.
- Costs: every guest message now answers with a `Set-Cookie`. Without the
  setting nothing changes: the cookie stays permanent. With one, a guest who
  stays silent longer than it loses their thread in that browser, so keep it
  at least as long as the threads.

## 1.6.0 - 2026-11-30

- A visitor who never wrote no longer costs a request beyond `embed.js`.
  `embed.js` now tells the widget whether the browser holds the guest cookie,
  which only sending a message sets, and without it the widget skips its
  first conversation check and the one on returning to the tab. On a
  marketing site that halves the requests to Rails per page view.
- Pages that render `livechat_tag` keep asking: the host may cache its HTML,
  and a cached "never wrote" would hide a returning guest's unread badge.
  Only the never-cached `embed.js` states the hint.
- Polling a thread no longer queries attachments once per message: the
  visitor endpoint and the inbox preload them.
- The README's guide to embedding on a site this app doesn't render covers
  what the proxy must do (with a Cloudflare Pages Function), telling the
  surfaces apart, what each page view costs, and local development.
- Costs: `embed.js` must stay uncached, as it always was, because the widget
  now trusts its hint. A tab loaded before the visitor's first message in
  another tab stays quiet until it reloads or its panel opens. The config
  JSON gains a `guestThread` key.

## 1.5.0 - 2026-11-30

- `config.chat_path` takes a callable receiving the request, like `greeting`
  and `accent_color`. An app embedding the widget on a marketing site can keep
  its own sign-in-gated chat page for the app and return `false` (no page, no
  icon) or `nil` (the engine's page, through the proxy) on the marketing site.
  A host page was previously linked from both surfaces, where on the
  marketing site it answered 404 and sent a guest to a sign-in they could not
  pass.
- The reply email resolves it with a request rebuilt from the page the
  visitor last wrote from: that URL, its host and its `Origin`. The same
  callable then picks the right link for a marketing-site guest and for a
  signed-in user.
- `Livechat.chat_path` takes `request:`, and `Livechat.settings_for` returns
  the resolved `chat_url`.
- Costs: a callable runs on every widget render and every reply email. In the
  email it sees no cookies, session or custom headers, only URL, host and
  `Origin`, so a callable keyed on a proxy header alone treats every email as
  the app surface. A callable that raises stops that reply email. A plain
  string, `nil` or `false` behaves exactly as in 1.4.

## 1.4.0 - 2026-11-21

- Add the chat as a page. `<mount_path>/chat` (default `/livechat/chat`) shows
  the visitor their own conversation filling the window, so a visitor has a
  URL for their chat: link it from your nav with `Livechat.chat_path`. The URL
  names no conversation. It is resolved from the signed-in id or guest cookie,
  like the widget, so a forwarded link shows a stranger only their own empty
  chat. Guests keep it only in the browser that holds their cookie.
- Add `livechat_chat`, the same chat filling an element of your own page and
  layout, and `config.chat_path` to point everything at that page (the
  engine's page then redirects there) or `false` to turn the page off.
- The widget panel gets an "open as a page" icon. For guests, the reply
  email's "Continue the conversation" link opens the chat page on the origin
  they last wrote from, instead of that page itself. Signed-in visitors keep
  the link to their last page, which can send them through the host's sign-in;
  the engine's page cannot, and would show a signed-out reader an empty chat.
  A host `chat_path` is linked for everyone. Messages written on the chat page
  do not overwrite the "where they got stuck" page URL.
- `Livechat.chat_path(locale:)` adds the language to a nav link: the engine's
  page does not run the host's locale switching.
- Costs: one new public, session-bearing route under the mount path, so a host
  rule matching everything under it (an embed proxy, a CSP or cache rule) now
  covers an HTML page too. One new locale key, `open_page`, in all 26
  locales. The chat page needs no migration. The widget now removes a stale
  copy of its root that a restored Turbo snapshot carries, before mounting a
  fresh one.
- Messages get a foreign key to their conversation. Fresh installs create
  it; existing installs add it with
  `bin/rails generate livechat:foreign_key && bin/rails db:migrate`. Every
  deletion in the engine already went through `destroy`, so nothing changes in
  normal use, but a bulk `delete_all` on conversations used to leave their
  messages behind and now raises instead. On PostgreSQL the generated
  migration adds the key unvalidated and validates it in a second statement,
  so it does not block writes and strong_migrations accepts it.
- Costs of the key: a host that deletes conversations with `delete_all` must
  delete their messages first or use `destroy`. The migration fails if
  messages already point at a deleted conversation; the generator prints the
  query that finds them. Elsewhere than PostgreSQL it is a plain
  `add_foreign_key`, which on MySQL can rebuild and lock `livechat_messages`
  while it runs: run it at a quiet moment on a large table.

## 1.3.0 - 2026-11-14

- Add `data-livechat-badge-class` to `data-livechat-open` elements. The unread
  badge on that opener gets the host's classes and none of the built-in style,
  so a Tailwind or daisyUI app can use its own badge without overriding ours.
  The built-in style is injected outside any cascade layer, so before this a
  host had to outrank it with a more specific selector of its own. Openers
  without the attribute look and behave as before.

## 1.2.2 - 2026-10-18

- Clarify the widget's resolved message in all 26 locales: visitors can send
  another message whenever they need help. Follow-ups keep the same thread
  and history; different questions still share one open/resolved status.
  The longer guidance can wrap across more than one line in the timeline.

## 1.2.1 - 2026-10-18

- Bind the inbox status form's CSRF token to the actual resolve or reopen
  destination. Status changes and replies use local forms so older host apps
  do not require Rails UJS to supply their tokens; CSRF checks stay enabled.
- Return focus to the agent composer after a reply, including Ctrl/Cmd+Enter
  in the split-pane inbox. One form-destination marker is kept in per-tab
  session storage for the next navigation; message bodies are not stored.
  Ordinary inbox visits keep their existing focus behavior.

## 1.2.0 - 2026-10-18

- Add Rails edge CI and experimental Ruby 4.0+ Ractor request support. The host
  must opt into `Rails.application.ractorize!` and use the upstream Rack/I18n
  dependencies documented in `docs/ractors.md`.
- Exercise actual multipart uploads and private downloads in worker Ractors
  when Active Storage is installed, alongside the optional-dependency-free host.
- Exercise signed Action Cable stream tokens and worker-originated broadcasts;
  broadcasts are coordinated with the main Cable server.
- Prepare immutable widget assets and a frozen configuration snapshot at
  Ractorization. Callbacks still run for each request, with isolated captures;
  callbacks that capture mutable state fail at boot with the setting name.
  Normal Rails boots retain mutable configuration and lazy asset loading.
- Bridge framework operations that are not yet Ractor safe (mounted URL
  generation, digests/key derivation and attribute factories) to the main
  Ractor. This adds dispatch overhead in Ractor mode; it is compatibility
  support, not a claim of improved throughput. Existing Rails 7.1–8.1 installs
  need no migration or initializer changes.

## 1.1.0 - 2026-09-25

- **The widget can now live on a site this app does not render.** A static
  marketing site that proxies the mount path through to Rails loads the whole
  widget from one tag — `<script src="/livechat/embed.js" defer>` — and never
  reproduces the config block itself. `?locale=` picks the copy. The response is
  never cached; the widget code it pulls in stays immutably cached as before.
- Added `config.allowed_embed_origins`. A page served from a listed origin
  cannot carry a Rails CSRF token, so a matching request is exempted from
  forgery protection. The exemption rests on the `Origin` header, which the
  browser sets and page script cannot forge; it covers only the widget's own
  visitor endpoints, never the inbox; and a request that sends no `Origin` at
  all — curl, a server-side client — is never treated as embedded.
- Added `Livechat.public_paths`: the endpoints that answer with JavaScript, JSON
  or a file and need no Rails session. Hosts that mint a CSP nonce (or anything
  else) from the session per request can skip these, rather than handing a
  cookie to every visitor who only ever loaded the page.
- `greeting`, `reply_time_text`, `launcher_label`, `show_launcher` and
  `accent_color` each accept a callable receiving the request, the way
  `avatar_url` already did. One app serving both an in-app widget and an
  embedded one can greet each surface differently, and show the bubble on one
  but not the other.

## 1.0.0 - 2026-08-11

- **The 1.x record names are settled.** `Livechat::Conversation` and
  `Livechat::Message` are now documented as stable model constants rather than
  being collapsed into a generic `Post`; the distinction preserves the thread
  aggregate and the messages it owns.
- **A real Chrome test now proves the core support loop:** a visitor opens the
  widget and sends a message, an agent reads and answers it in the inbox, and
  the same visitor sees the reply back in the widget. Capybara and Selenium are
  development/test dependencies only.
- **Attachments stay behind the conversation gate.** Full and byte-range data
  now streams directly with a private, `no-store` cache policy after the
  request is authorized. The URL is unchanged; audio playback gains seeking,
  and no reusable Active Storage service URL leaves the engine.
- Added `Livechat::Conversation.purge_resolved(older_than:)` for explicit host
  retention jobs. It destroys only resolved conversations older than the
  supplied cutoff, cascades through messages and the configured Active Storage
  lifecycle, and returns the number destroyed. Nothing is deleted
  automatically.
- Added a security policy documenting stored visitor/message data, the shared
  agent-inbox boundary, attachment risks, notifications, deletion, retention,
  and private vulnerability reporting. Submitted page URLs now accept only
  HTTP(S) and drop credentials, query strings, and fragments before storage,
  keeping tokens out of the database and notification emails.
- Hosts that load Action View from an initializer boot normally. The widget
  helper is loaded from `lib` before the engine registers its Action View hook;
  `livechat_tag` and `livechat_button` are unchanged.
- Supported combinations are Ruby 3.2 through 4.0 and Rails 7.1 through 8.1;
  Rails now has a `< 9` upper bound. Release validation runs the browser test,
  lint and JavaScript checks, builds the gem, verifies RubyGems indexing, and
  creates the GitHub Release.
- Existing 0.x installs need no migration, initializer change, constant alias,
  or model rename. The new Rails upper bound, query-free stored page URLs, and
  direct attachment streaming behavior are the compatibility costs.

## 0.10.1

- **The demo inbox is now a live setup walkthrough.** The open conversation
  teaches the visitor-to-agent reply loop, captured page and identity context,
  and unread state. The resolved conversation records the production checklist:
  render the tag, protect the staff inbox, and configure signed-in visitors.
- `livechat:seed_demo` still rebuilds messages inside its two demo conversations
  on every run, so replies or edits made in those threads are discarded. It
  does not change real conversations.

## 0.10.0

- **The open/resolved switch is now the family's shared component.** It looks the
  same and sits where it sat, but it is `.status-switch` in the shared core of
  `dashboard.css` rather than this gem's own `.status-toggle`, so ideasbugs could
  adopt it for its three statuses instead of growing a second near-identical
  control. `.status-toggle`, `.status-toggle-form`, `.is-open` and `.is-resolved`
  are gone — that is the breaking change if you styled them.
- Each half is now its own target: `Open` reopens, `Resolved` resolves, via
  `formaction` on two submit buttons in one form. Before, the whole pill was one
  button that flipped whichever way it was not. The half that is already current
  is inert, so clicking it can no longer log a reopen of an open chat. The
  sliding highlight went with the rewrite — it never animated anyway, since
  resolving reloads the page and the pill arrives already in its new position.
  `POST /:id/resolve` and `POST /:id/reopen` are unchanged.

## 0.9.1

- **The conversation heading reads as one block.** The visitor's email and locale
  moved out of their own row and sit directly under the name, inside a
  `.panel-titles` wrapper, and the open/resolved switch is pinned to the right
  edge of the heading row with `margin-left: auto` rather than relying on the
  row's `space-between` — a long name no longer drags the switch inward. If you
  targeted `.context-line` as a child of `.detail-panel`, it is now a child of
  `.panel-head`.

## 0.9.0

- **One design system across the family.** The stylesheet now opens with a
  shared core — the colour tokens, `.page-head`, `.tabs`, `.filters`, `.card`,
  `.badge`, buttons and form controls, and the `.dashboard-shell` +
  `.record-row` + `.detail-panel` two-pane dashboard — identical in all five
  gems of the family, apart from the `--lvc-` prefix. The five had drifted:
  sidebars between 380px and 430px, reading columns between 860px and 1020px,
  two different tab styles and three different button styles. The sidebar is
  now 330–430px everywhere, a reading page 1020px, a dashboard 1280px.
  Everything below the `GEM-SPECIFIC` banner is what only this gem has.
- **The inbox markup uses the shared class names.** `.inbox-shell`,
  `.inbox-sidebar` and `.inbox-thread` are `.dashboard-shell`,
  `.dashboard-sidebar` and `.dashboard-detail`; `.conversation-list`,
  `.conversation-row`, `.conversation-main`, `.conversation-topline`,
  `.conversation-meta`, `.conversation-time` and `.conversation-side` are
  `.record-*`, with `.conversation-name` becoming `.record-name` and
  `.conversation-preview` `.record-copy`; `.conversation-panel` is
  `.detail-panel` and its `.head-row` is `.panel-head`. The body class on the
  inbox is `lvc-index` (was `lvc-inbox`) and the polling element is
  `#lvc-poll` (was `#lvc-index`). A conversation row now reads name, then
  message preview, then ids — the order the sibling gems use. If you styled or
  scripted any of those names in a host app, that is the breaking change — no
  configuration, route or database change is involved.
- **The narrow-screen rules work again.** The `max-width: 760px` block sat above
  the component rules it means to override, and CSS nesting adds no specificity,
  so the desktop grid won every tie: showing one pane at a time on a phone had
  quietly stopped working. The media query moved to the end of the file.
- Smaller fixes that came with the shared core: a submit input is styled as a
  button rather than a full-width field, the filter row keeps its search box and
  button on one line, and a `code.key` truncates inside a list row instead of
  wrapping over three lines.

## 0.8.0

- **`config.agent_layout` now works on its own.** The inbox's stylesheet and
  script were declared in the gem's layout, so replacing that layout dropped
  both: unstyled inbox with its thread polling and keyboard submit dead. They
  move into the views, so every layout gets them with nothing asked of the host.
- **The dashboard stylesheet no longer claims selectors it does not own.** It
  styled bare `*`, `body` and `a`, and its `.container`, `.card` and `.tabs` are
  names other frameworks use too. Component rules now nest inside a
  `.lvc-dashboard` wrapper the views render, and every custom property is
  `--lvc-` prefixed — that collision ran both ways, so a host defining `--bg`
  recoloured the inbox just as easily.
- **Added `config.base_controller_class`.** Name the controller your own admin
  inherits from and the inbox adopts its layout, helpers, authentication and
  request context. It reparents the inbox only — the widget, visitor API and
  attachment proxy stay on the engine's public controller, so it can never
  demand a staff session from a visitor starting a chat. Default is unchanged.
- **Migrations follow the host's `primary_key_type`,** including the engine's own
  `messages -> conversations` foreign key, which has to match or a bigint column
  ends up pointing at a uuid table. A uuid-keyed app has a uuid
  `active_storage_attachments.record_id`, so bigint tables here could never hold
  a message attachment: `attach` raised `NotNullViolation`.
- **Dropped the `id: /\d+/` constraints** on the attachment and conversation
  routes, which were what forced the tables to be bigint. Ordering already
  disambiguates: every fixed-name route is declared first.
- **`t.references :conversation` no longer creates its own index.**
  `(conversation_id)` is a leftmost prefix of the `(conversation_id, id)` index
  the migration already adds, so it answered no query the wider one could not.
  Existing installs keep theirs until they drop it:
  `remove_index :livechat_messages, :conversation_id`.
- A `BackboneTest` now fails the build on any of the above regressing.

## 0.7.2

- Adds `AGENTS.md`: install and integration instructions written for coding
  agents — the request-shaped config lambdas, the two settings email needs, why
  polling is the default and Action Cable is opt-in, and the mistakes agents
  actually make. It ships inside the gem, so
  `cat "$(bundle show livechat)/AGENTS.md"` works from a host app.
- The dummy app pins `queue_adapter = :test` for the test suite. Attaching a
  file enqueues Active Storage's analysis job, and the default `:async` adapter
  runs it on a background thread with its own database connection — writes no
  test transaction covers, which is how a suite starts failing order-dependently
  in a test that never created a row. No effect on the gem itself.

## 0.7.1

- Removed the translucent border and background from the customer-facing
  avatar so app logos sit cleanly on the widget header.

## 0.7.0

- Added `config.avatar_url`, accepting a URL or per-request callable, to show
  an optional customer-facing avatar in the visitor widget header. Failed
  images disappear cleanly, and external image requests omit the referrer.
- Added `bin/rails livechat:seed_demo` for idempotent sample conversations in
  development and demo environments.

## 0.6.8

- Fixed Rails 7.1 compatibility for attachment configuration by avoiding the
  dynamic Active Storage `service:` lambda on versions that only accept a
  concrete service name.

## 0.6.7

- Added `config.agent_layout`, letting host apps render the Livechat inbox
  inside their own admin layout while keeping the standalone gem layout as the
  default.

## 0.6.6

- Expanded the desktop visitor widget into a taller, wider panel with equal
  viewport padding above and below, while preserving the existing full-screen
  mobile chat behavior.

## 0.6.5

- Added `mount_livechat at: "/livechat"` as the install-time route helper,
  keeping `config.mount_path` synchronized with the mounted engine path while
  preserving manual `mount Livechat::Engine` compatibility.
- Extracted the dashboard stylesheet into a same-origin, fingerprinted
  `/dashboard.css` endpoint and added CSP meta tags to the dashboard layout.
  The public widget remains pipeline-free and controller-served.
- Added `config.storage_service`, so host apps can route Livechat attachments
  to a named Active Storage service instead of the app default.

## 0.6.4

- Hardened the visitor widget composer against host app form-control styles, so
  embedded textareas no longer pick up an extra border or shadow.
- Matched the visitor widget's chat surface to the inbox pattern: white thread
  background, gray support bubbles, and visible timestamps.
- Fixed stale typing indicators by clearing each side's typing hint when they
  send and suppressing the hint when a new message arrives.
- Renamed the default inbox title to `LiveChat` across shipped locales while
  keeping it overridable through `livechat.dashboard.title`.
- Simplified inbox conversation context by showing visitor email as plain text,
  removing the page URL from the thread header, and keeping direct
  `/livechat/:id` pages scrollable after the two-column inbox layout.

## 0.6.3

- Replaced the selected thread's separate status badge and resolve/reopen
  button with a compact Open/Resolved status toggle.
- Refreshed the README inbox screenshots to show the new status toggle.

## 0.6.2

- Reworked the inbox into a two-column desktop layout: conversation list on the
  left, selected thread on the right, with live message polling preserved.
- Improved the conversation list with compact rows showing the visitor, last
  message preview, unread count, relative activity time, and participating
  agent avatars.
- Kept mobile as a focused single-pane inbox/thread flow.

## 0.6.1

- Repositioned the docs around in-app support messaging for Rails: users ask
  for help from the page where they got stuck, and teams answer from the
  mounted inbox without SaaS, third-party scripts, or a separate support app.
- Added `message:` to `livechat_button`, so contextual support buttons can open
  the widget and prefill the composer in one helper call.
- Updated the PRD to match the current shipped feature set through 0.6.0.

## 0.6.0

- Improved unread notification emails. Team emails now summarize the unread
  visitor burst with up to five messages, attachment names, visitor email,
  locale, page URL, and a count of any additional unread messages. Visitor
  reply emails now summarize unread agent replies the same way.
- Added lightweight typing indicators. Visitors can see when an agent is
  typing, and agents can see when the visitor is typing, using short-lived
  cache hints over the existing polling endpoints. No database migration or
  mandatory Action Cable setup required.

## 0.5.4

- Balanced the recording controls visually: the stop/finish square now uses
  the same icon box as the cancel control, so the actions read with equal
  weight in the composer.

## 0.5.3

- Refined the audio recording controls. While recording, the composer now
  shows a compact REC pill with a stable timer, an icon-only discard control,
  and an icon-only stop control. Sending is disabled until recording is
  stopped or cancelled.

## 0.5.2

- Added audio messages. Visitors can record a voice note from the widget, send
  it as an attachment, and both visitors and agents can play audio files
  inline in the conversation.
- Tightened the mobile chat modal scroll lock for iOS keyboard edge cases. The
  widget now locks both root elements, blocks touch scrolling that escapes the
  chat thread, and re-checks the lock when the viewport switches between phone
  and desktop widths while the panel is open.

## 0.5.1

- Fixed the mobile chat panel letting the page scroll behind it (and the host
  page showing through above/below the panel) while the keyboard was open.
  The scroll lock now pins `<body>` with `position: fixed` — `overflow:hidden`
  alone is ignored by iOS Safari for touch — so the background is truly frozen
  and the keyboard-pinned panel covers the visible area with no gaps.

## 0.5.0

- The full-screen mobile panel now survives the on-screen keyboard. On phones
  the panel is a fixed `100dvh` box, and iOS Safari draws the keyboard over it
  without resizing it — so the composer and send button ended up hidden behind
  the keyboard with a big empty gap above. The widget now pins the open panel
  to the `visualViewport` (the area left visible above the keyboard), shrinking
  its height and following the viewport offset so the composer sits just above
  the keyboard and the newest message stays in view. Desktop popover behaviour
  is unchanged (the pinning only runs while the mobile full-screen media query
  matches), and browsers without the `visualViewport` API simply keep the old
  CSS behaviour.
- The desktop-only expand/collapse control is now actually hidden on phones,
  where the panel is already full-screen. (The mobile rule existed but lost on
  specificity to the base button style, so the button was still showing.)

## 0.4.8

- A conversation with image attachments now opens scrolled to the bottom, not
  mid-thread. Images load after the initial scroll and grow the thread, so both
  the inbox and the widget now re-pin to the bottom as each image loads (and
  the inbox keeps you pinned until you scroll up). Fixes threads with
  screenshots opening somewhere in the middle.

## 0.4.7

- The inbox reply composer now matches the visitor widget: one bordered box
  with the reply on top and a toolbar row (paperclip left, circular send
  right) inside it, lit on focus — instead of a textarea flanked by loose
  buttons. The reply field auto-grows as you type, and file chips ride inside
  the box.

## 0.4.6

- Inbox conversation page no longer scrolls the whole page. It now fills the
  viewport with the message thread as the only scrolling region and the reply
  composer pinned at the bottom — so sending a reply keeps you at the newest
  message instead of jumping the page up to the redirect anchor. (A real
  chat-app layout, matching the visitor widget.)

## 0.4.5

- The widget's injected stylesheet now refreshes itself when its content
  changes, instead of being injected once and never replaced. Turbo keeps
  `<head>` across visits, so a tab that moved from an old widget build to a new
  one (after you ship an update) could keep the stale `<style>` and show new
  markup with old CSS until a full reload — now the styles are as
  self-freshening as the fingerprinted script URL. (Fixes 0.4.4's composer and
  header CSS not taking effect until a hard reload.)

## 0.4.4

- Expand / collapse the chat on desktop. A new header control grows the panel
  to a roomier size (and back) for long threads and image-heavy chats; the
  choice is remembered across Turbo visits. Hidden on phones, where the panel
  is already full-screen. Translated across all 26 locales.
- Composer polish: dropped the doubled focus ring (one quiet accent border
  now), and flattened Safari's default textarea bevel that showed as a second
  box inside the composer.
- Fixed a message bubble bleeding over the header's bottom edge while scrolling
  a long thread (a flexbox scroll-containment + stacking fix).

## 0.4.3

- Unified composer. The message box, attach button and send button are now one
  bordered container (the textarea on top, a toolbar row with the tools on the
  left and a circular send on the right) that lights up on focus — instead of a
  textarea flanked by loose buttons. Reads as a single control, closer to what
  people expect from a chat composer. Pending-file chips ride inside the box.

## 0.4.2

- Breathing room between the widget's pending-file chips and the composer —
  the chip row now has bottom padding, so it no longer sits flush against the
  message input.

## 0.4.1

- Consistent attachment UI across both sides. The inbox reply now shows the
  same quiet paperclip + file chips (with per-file remove) as the visitor
  widget, instead of the browser's raw "Choose Files" control — progressively
  enhanced, so the native input still works without JavaScript. Also fixed the
  widget's attach button rendering as a solid-blue second button (a CSS
  specificity slip); it's now a quiet paperclip, with the accent reserved for
  Send.

## 0.4.0

- **File attachments.** Visitors and agents can attach images and documents to
  a message — a paperclip in the widget composer, a file field on the inbox
  reply. Images render inline in the thread; other files show as download
  links. Every file is served through the engine's own gated route (agent, or
  the visitor who owns the conversation) and streamed inline — never a public,
  long-lived Active Storage URL. A message can carry files with no text.
  On by default wherever the host has Active Storage; where it's absent the
  widget quietly stays text-only. Tunable: `attach_files`, `max_attachments`,
  `max_attachment_size`, `allowed_attachment_types`.
- **Optional Action Cable push.** Off by default — polling remains the
  transport and needs nothing from your app. Turn on `config.action_cable` and
  a new message nudges the widget and the inbox to refresh the instant it's
  sent, with polling still the fallback (a dropped socket never means a missed
  message). The widget speaks the Action Cable protocol over a plain
  WebSocket — no `@rails/actioncable`, no build step — and only ever subscribes
  to a per-conversation stream the server cryptographically signed for it, so
  no one can listen to a thread they weren't shown.
- New attachment strings translated across all 26 shipped locales.

## 0.3.6

- The opening greeting is now styled as a support message bubble (with a
  generic "Support" label) instead of a muted line, so the panel reads like
  a warmly-opened conversation. Deliberately generic — no fake individual,
  avatar, or presence — and still client-only (never stored, never in the
  agent inbox).

## 0.3.5

- The inbox thread now appends new messages live instead of showing a
  "New messages — refresh" link — no page reload, so an agent's half-written
  reply is never lost, and scroll position is kept unless you're at the
  bottom. Visitor messages are marked read as they stream in. Still polling
  (no Action Cable), still draft-safe.

## 0.3.4

- Docs: show how to wire `current_user` with Rails 8's built-in authentication
  (`bin/rails generate authentication`), alongside the existing Devise/Warden
  example — in the README and the generated initializer.

## 0.3.3

- Accessibility: on phones (where the panel is a full-screen modal) focus is
  trapped inside it and page scroll is locked behind it; closing restores
  focus to whatever opened the chat. Errors and the email-saved note are now
  announced to screen readers. The desktop popover deliberately stays
  non-modal — you can read the page while chatting.

## 0.3.2

- The chat panel is full-screen on phones (≤480px) — a conversation is an
  app screen, not a floating card. Inputs are 16px on mobile so iOS Safari
  never zoom-jumps on focus; the composer respects the home-indicator safe
  area; thread scrolling no longer rubber-bands the page behind it.

## 0.3.1

- The Agents column shows initials avatars (deterministic colors, full name
  on hover) instead of a comma-joined list.

## 0.3.0

- Inbox search: visitor name, email, and full message text, scoped to the
  current tab.
- The conversation list keeps itself fresh (new messages, new threads,
  resolves) — without ever reloading over a search in progress.
- An Agents column on the list shows which teammates have worked each thread.

## 0.2.1

- With `show_launcher = false` the panel now sits in the corner instead of
  hovering 66px above a launcher bubble that isn't there.

## 0.2.0

- Unread count badges on `data-livechat-open` elements, so launcher-less
  setups (`show_launcher = false`) still surface waiting replies.
- Message prefill: `data-livechat-message="…"` on any opener, or
  `window.Livechat.open("…")` — seeds the message box for contextual asks,
  never overwriting a visitor's draft.

## 0.1.0

- Initial release: floating chat widget (guests + signed-in visitors, one
  thread per visitor, email capture), team inbox with signed replies,
  resolve/reopen with system messages, unread tracking on both sides,
  polling transport (no Action Cable required), built-in notification
  emails in both directions (one per unread stretch), `on_visitor_message` /
  `on_agent_message` hooks, per-IP rate limiting, 26 languages, RTL, strict
  CSP support.
