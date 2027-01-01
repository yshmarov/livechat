/*
 * livechat dashboard — the inbox, drawn in the browser from the inbox JSON API
 * (<mount>/inbox/...). Served as a same-origin script so it works under strict
 * CSPs (no inline handlers), with no framework and no build step.
 *
 * The page is a shell: a <script data-livechat-inbox> config block (which page
 * this is, the API's path, the CSRF token, the labels) and an empty
 * #lvc-inbox. Three pages fill it:
 *
 *   index   the list, with the selected thread beside it (?conversation_id=)
 *   thread  one thread on its own (/:id)
 *   new     the first message to a visitor who never wrote (/new?visitor_id=)
 *
 * Visitor data is only ever set as text (textContent, attribute values), never
 * as HTML. The list keeps itself fresh in place; a thread appends new messages
 * without touching a half-written reply. Cmd/Ctrl+Enter sends.
 *
 * Every page keeps the tab title's unread count current and, if the agent
 * turned them on, shows a desktop notification for a new visitor message
 * while the tab is in the background.
 */
(function () {
  "use strict";

  var POLL_MS = 5000;
  var HIDDEN_POLL_MS = 15000;
  var NOTIFY_KEY = "livechat:inbox-notify";
  var config = null;
  var strings = {};

  function ready(fn) {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", fn);
    } else {
      fn();
    }
  }

  ready(function () {
    var block = document.querySelector("script[data-livechat-inbox]");
    var root = document.getElementById("lvc-inbox");
    if (!block || !root) return;
    try { config = JSON.parse(block.textContent); } catch (e) { return; }
    strings = config.strings || {};
    // Turbo Drive restores a page from its cache as it was left, already drawn.
    root.textContent = "";
    var drawn = root.parentNode.querySelector(".notify-toggle");
    if (drawn) drawn.remove();

    var alerts = inboxAlerts(root);
    if (config.mode === "index") inboxPage(root, alerts);
    else if (config.mode === "thread") threadPage(root, alerts);
    else if (config.mode === "new") firstMessagePage(root);
  });

  // --- The three pages -----------------------------------------------------

  // The list on the left, the selected thread on the right. State lives in
  // the URL (status, q, site, offset, conversation_id), so every row, tab and
  // pager link is a real link, and Back walks through what the agent opened.
  function inboxPage(root, alerts) {
    var state = stateFromUrl();
    var token = null;
    var thread = null;

    var shell = el("div", { class: "dashboard-shell" });
    var sidebar = el("aside", { class: "dashboard-sidebar", "aria-label": strings.conversations });
    var tabs = el("div", { class: "tabs" });
    var filters = el("form", { class: "filters", role: "search" });
    var list = el("div", { class: "record-list" });
    var pager = el("div", { class: "pager" });
    var detail = el("main", { class: "dashboard-detail", "aria-label": strings.current_chat });
    sidebar.append(tabs, filters, list, pager);
    shell.append(sidebar, detail);
    root.appendChild(shell);

    var search = el("input", { type: "search", name: "q", placeholder: strings.search, "aria-label": strings.search });
    var siteSelect = el("select", { name: "site", "aria-label": strings.site });
    siteSelect.hidden = true;
    var searchButton = el("button", { type: "submit", text: strings.search });
    filters.append(siteSelect, search, searchButton);

    filters.addEventListener("submit", function (event) {
      event.preventDefault();
      go({ status: state.status, q: search.value.trim(), site: siteSelect.value, offset: 0, conversation_id: null });
    });
    siteSelect.addEventListener("change", function () { filters.requestSubmit(); });

    // Plain left clicks on our own links navigate in place; anything else
    // (a new tab, a modifier) is left to the browser, since the href is real.
    root.addEventListener("click", function (event) {
      var link = event.target.closest && event.target.closest("a[data-state]");
      if (!link || event.defaultPrevented || event.button !== 0) return;
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      go(JSON.parse(link.getAttribute("data-state")));
    });
    window.addEventListener("popstate", function () {
      // Back into an inbox entry after the host replaced the page (Turbo
      // Drive): nothing of ours is on screen to update, so load it afresh.
      if (!root.isConnected) return window.location.reload();
      state = stateFromUrl();
      apply(true);
    });

    var toggle = notifyToggle();
    if (toggle) {
      var head = root.parentNode.querySelector(".page-head");
      if (head) head.appendChild(toggle);
      else sidebar.insertBefore(toggle, tabs);
    }

    // The token poll is shared with the tab title and alerts; a new token
    // reloads the list.
    // A read elsewhere (another agent's tab) leaves the token alone but
    // changes the unread count, and with it the badges.
    var unread = null;
    alerts.listen(function (data) {
      if (document.hidden || !root.isConnected) return;
      if (document.activeElement === search || search.value.trim() !== (state.q || "")) return;
      var moved = token !== null && (data.token !== token || (unread !== null && data.unread !== unread));
      unread = data.unread;
      if (moved) loadList();
    });
    alerts.onOpen(function (id) {
      go({ status: state.status, q: state.q, site: state.site, offset: state.offset, conversation_id: id });
    });

    apply(true);

    function go(next) {
      var listChanged = ["status", "q", "site", "offset"].some(function (key) {
        return String(next[key] || "") !== String(state[key] || "");
      });
      state = next;
      history.pushState(null, "", urlFor(state));
      apply(listChanged);
    }

    function apply(reloadList) {
      search.value = state.q || "";
      if (reloadList) loadList();
      else markActiveRow();
      showThread();
    }

    function loadList() {
      return api("GET", "/conversations" + query({
        status: state.status, q: state.q, site: state.site, offset: state.offset || null
      })).then(function (response) {
        if (!response.ok) return;
        var data = response.data;
        token = data.token;
        state.status = data.status;
        renderTabs(data);
        renderSites(data);
        renderRows(data);
        renderPager(data);
        if (data.cable && !list.cable) list.cable = openCable(data.cable, checkForChanges);
      }).catch(ignore);
    }

    // A cheap token first; the list itself only when something moved (see
    // the listener above). Never while the agent is typing a search, whose
    // letters must not be eaten.
    function checkForChanges() {
      alerts.check();
    }

    function renderTabs(data) {
      tabs.textContent = "";
      Object.keys(data.counts).forEach(function (status) {
        var link = stateLink({ status: status, q: state.q, site: state.site, offset: 0, conversation_id: null });
        if (status === data.status) link.className = "active";
        link.append(strings["status_" + status] || status, " ");
        link.appendChild(el("span", { class: "count", text: String(data.counts[status]) }));
        tabs.appendChild(link);
      });
    }

    // Only when there is more than one site to choose from.
    function renderSites(data) {
      siteSelect.hidden = data.sites.length === 0;
      siteSelect.textContent = "";
      siteSelect.appendChild(el("option", { value: "", text: strings.all_sites }));
      data.sites.forEach(function (site) {
        var option = el("option", { value: site, text: site });
        if (site === data.site) option.selected = true;
        siteSelect.appendChild(option);
      });
    }

    function renderRows(data) {
      list.textContent = "";
      if (!data.conversations.length) {
        list.appendChild(el("p", { class: "empty", text: strings.empty }));
        return;
      }
      data.conversations.forEach(function (conversation) {
        var row = stateLink({
          status: state.status, q: state.q, site: state.site, offset: state.offset, conversation_id: conversation.id
        });
        row.className = "record-row" + (conversation.unread > 0 ? " unread" : "");
        row.setAttribute("data-conversation-id", conversation.id);

        var time = el("span", { class: "muted record-time", text: timeAgo(conversation.last_activity_at) });
        var meta = el("span", { class: "muted record-meta" }, [
          el("span", { class: "case-id", text: "#" + conversation.id })
        ]);
        if (conversation.site) meta.appendChild(el("span", { class: "site", text: conversation.site }));
        if (conversation.email && conversation.email !== conversation.name) {
          meta.appendChild(el("span", { text: conversation.email }));
        }
        row.appendChild(el("span", { class: "record-main" }, [
          el("span", { class: "record-topline" }, [
            el("span", { class: "record-name", text: conversation.name }), time
          ]),
          el("span", { class: "muted record-copy", text: conversation.preview || "" }),
          meta
        ]));

        var side = el("span", { class: "record-side" });
        if (conversation.unread > 0) {
          side.appendChild(el("span", { class: "badge unread-count", text: String(conversation.unread) }));
        }
        var avatars = el("span", { class: "avatars" });
        conversation.agents.forEach(function (label) { avatars.appendChild(avatar(label)); });
        side.appendChild(avatars);
        row.appendChild(side);
        list.appendChild(row);
      });
      markActiveRow();
    }

    function renderPager(data) {
      pager.textContent = "";
      var offset = data.offset;
      if (offset > 0) {
        pager.appendChild(stateLink({
          status: state.status, q: state.q, site: state.site,
          offset: Math.max(offset - data.per_page, 0), conversation_id: null
        }, strings.newer));
      }
      if (data.more) {
        pager.appendChild(stateLink({
          status: state.status, q: state.q, site: state.site, offset: offset + data.per_page, conversation_id: null
        }, strings.older));
      }
    }

    // The open thread is being read, so it never shows an unread badge, even
    // when the list loaded a moment before the thread marked it read.
    function markActiveRow() {
      var rows = list.querySelectorAll(".record-row");
      for (var i = 0; i < rows.length; i++) {
        var active = String(state.conversation_id) === rows[i].getAttribute("data-conversation-id");
        rows[i].classList.toggle("active", active);
        if (!active) continue;
        rows[i].classList.remove("unread");
        var badge = rows[i].querySelector(".unread-count");
        if (badge) badge.remove();
      }
    }

    function showThread() {
      var id = state.conversation_id;
      if (thread && String(thread.id) === String(id)) return;
      if (thread) thread.destroy();
      thread = null;
      detail.textContent = "";
      shell.classList.toggle("has-selected", !!id);

      if (!id) {
        detail.appendChild(el("div", { class: "empty-state" }, [
          el("h2", { text: strings.select_conversation }),
          el("p", { class: "muted", text: strings.select_conversation_hint })
        ]));
        return;
      }
      var back = stateLink({ status: state.status, q: state.q, site: state.site, offset: state.offset,
                             conversation_id: null }, "← " + strings.back);
      detail.appendChild(el("p", { class: "mobile-back" }, [back]));
      thread = threadPanel(detail, id, {
        autofocus: false,
        onChange: checkForChanges,
        // A link to a thread that is gone, or in another tenant: show the list.
        onMissing: function () {
          state.conversation_id = null;
          history.replaceState(null, "", urlFor(state));
          showThread();
          markActiveRow();
        }
      });
    }

    function stateLink(target, text) {
      // data-turbo="false": in a host layout running Turbo Drive, these
      // clicks are ours to handle in place, not Turbo visits.
      var link = el("a", { href: urlFor(target), text: text, "data-turbo": "false" });
      link.setAttribute("data-state", JSON.stringify(target));
      return link;
    }
  }

  // One thread, filling the page: what an emailed link opens.
  function threadPage(root, alerts) {
    threadPanel(root, config.conversation_id, { autofocus: true, onChange: alerts.check });
  }

  // The thread page's shape, empty, so the composer sits where it will stay.
  // The first message starts the thread, and the page moves to it.
  function firstMessagePage(root) {
    var visitor = config.visitor;
    var head = el("div", { class: "panel-head" }, [
      el("div", { class: "panel-titles" }, [
        el("h1", { text: visitor.label }),
        el("p", { class: "muted context-line", text: visitor.email || "" })
      ])
    ]);
    var threadEl = el("div", { class: "thread" }, [el("p", { class: "system", text: visitor.hint })]);
    var card = el("div", { class: "card" }, [threadEl]);
    root.appendChild(el("div", { class: "detail-panel" }, [head, card]));

    composer(card, {
      placeholder: strings.first_message_placeholder,
      autofocus: true,
      send: function (form) {
        form.append("visitor_id", visitor.id);
        return api("POST", "/conversations", form).then(function (response) {
          if (response.ok) {
            window.location.assign(config.inbox_path.replace(/\/$/, "") + "/" +
                                   response.data.conversation.id + "#message-" + response.data.message.id);
          }
          return response;
        });
      }
    });
  }

  // --- A thread: head, messages and composer --------------------------------

  // Renders conversation `id` into `container` and keeps it live: polls for
  // new messages and the visitor's typing, follows status changes, and posts
  // replies. Returns { id, destroy } so the list can swap threads.
  function threadPanel(container, id, options) {
    var path = "/conversations/" + encodeURIComponent(id);
    var latest = 0; // the id to poll after
    var shown = {}; // ids already in the thread: a poll may repeat some
    var lastAuthorKey = null;
    var lastAuthor = null;
    var seenThrough = null;
    var seenEl = el("p", { class: "seen", text: strings.seen });
    seenEl.hidden = true;
    var status = null;
    var timer = null;
    var socket = null;
    var destroyed = false;
    var stick = true;

    var panel = el("div", { class: "detail-panel" });
    var head = el("div", { class: "panel-head" });
    var titles = el("div", { class: "panel-titles" });
    var statusSwitch = el("div", { class: "status-switch" });
    var threadEl = el("div", { class: "thread", id: "thread" });
    var typingEl = el("p", { class: "typing", text: strings.visitor_typing });
    typingEl.hidden = true;
    var card = el("div", { class: "card" }, [threadEl]);
    head.append(titles, statusSwitch);
    panel.append(head, card);
    container.appendChild(panel);

    threadEl.addEventListener("scroll", function () {
      stick = threadEl.scrollHeight - threadEl.scrollTop - threadEl.clientHeight < 80;
    });

    var reply = composer(card, {
      placeholder: strings.reply_placeholder,
      autofocus: options.autofocus,
      send: function (form) {
        return api("POST", path + "/messages", form).then(function (response) {
          if (!response.ok) return response;
          // Fetch everything after the last message shown, not just the reply:
          // a visitor message that arrived since the last poll has a lower id
          // than the reply, and the reply has already marked it read.
          stick = true;
          if (options.onChange) options.onChange();
          return refresh(true).then(function () { return response; });
        });
      },
      typing: function () { api("POST", path + "/typing").catch(ignore); }
    });

    api("GET", path).then(function (response) {
      if (destroyed) return;
      if (response.status === 404 && options.onMissing) return options.onMissing();
      if (!response.ok) return;
      var data = response.data;
      renderHead(data.conversation);
      appendNew(data.messages);
      threadEl.appendChild(typingEl);
      setTyping(data.typing);
      setSeen(data.seen_through);
      scrollToTarget();
      timer = setInterval(refresh, POLL_MS);
      if (data.cable) socket = openCable(data.cable, refresh);
      // Opening a thread reads it: let the list drop its unread badge.
      if (options.onChange) options.onChange();
    }).catch(ignore);

    function renderHead(conversation) {
      titles.textContent = "";
      var context = [conversation.site, conversation.email, conversation.locale].filter(Boolean).join(" · ");
      titles.append(
        el("h1", {}, [conversation.name + " ", el("span", { class: "case-id", text: "#" + conversation.id })]),
        el("p", { class: "muted context-line", text: context })
      );
      renderStatus(conversation.status);
    }

    // The state it is in is lit and inert; the other one switches to it.
    function renderStatus(next) {
      if (next === status) return;
      status = next;
      statusSwitch.textContent = "";
      ["open", "resolved"].forEach(function (option) {
        var current = option === status;
        var button = el("button", { type: "button", class: "status-" + option + (current ? " current" : ""),
                                    text: strings["status_" + option] });
        if (current) {
          button.setAttribute("aria-current", "true");
        } else {
          button.addEventListener("click", function () {
            button.disabled = true;
            api("POST", path + (option === "resolved" ? "/resolve" : "/reopen")).then(function (response) {
              button.disabled = false;
              if (!response.ok) return;
              renderStatus(response.data.conversation.status);
              refresh();
              if (options.onChange) options.onChange();
            }).catch(function () { button.disabled = false; });
          });
        }
        statusSwitch.appendChild(button);
      });
    }

    // Polling skips a hidden tab; `now` is for after the agent's own write.
    function refresh(now) {
      if (!panel.isConnected) destroyed = true; // the host swapped the page out
      if ((document.hidden && !now) || destroyed) return Promise.resolve();
      return api("GET", path + "/messages" + query({ after: latest })).then(function (response) {
        if (destroyed || !response.ok) return;
        var data = response.data;
        var atBottom = threadEl.scrollHeight - threadEl.scrollTop - threadEl.clientHeight < 60;
        var added = appendNew(data.messages);
        setSeen(data.seen_through);
        renderStatus(data.status);
        setTyping(data.typing && !added.some(function (m) { return m.author === "visitor"; }));
        if (atBottom) threadEl.scrollTop = threadEl.scrollHeight;
      }).catch(ignore);
    }

    // Adds the messages not shown yet, and returns them. They are never compared
    // by id: where the host uses uuids, ids say nothing about order.
    function appendNew(messages) {
      var added = messages.filter(function (message) { return !shown[message.id]; });
      added.forEach(function (message) { shown[message.id] = true; });
      if (added.length) latest = added[added.length - 1].id;
      added.forEach(append);
      return added;
    }

    // Author headers group consecutive messages exactly as before: a new
    // header whenever the author changes, none after a system line.
    function append(message) {
      if (message.author === "system") {
        threadEl.appendChild(el("p", { class: "system", id: "message-" + message.id,
                                       text: message.text + " · " + message.at }));
        lastAuthorKey = null;
        lastAuthor = "system";
        setSeen(seenThrough);
        keepTypingLast();
        return;
      }

      var key = message.author + ":" + (message.name || "");
      if (key !== lastAuthorKey) {
        threadEl.appendChild(el("p", { class: "who " + message.author, text: message.name + " · " + message.at }));
        lastAuthorKey = key;
      }
      var bubble = el("div", { class: "msg " + message.author, id: "message-" + message.id });
      if (message.body) linkify(bubble, message.body);
      appendAttachments(bubble, message.attachments, keepBottom);
      threadEl.appendChild(bubble);
      lastAuthor = message.author;
      setSeen(seenThrough);
      keepTypingLast();
    }

    // "Seen" under the agents' newest message once the visitor has read it,
    // while nothing has been written after it.
    function setSeen(through) {
      seenThrough = through || null;
      seenEl.hidden = !(lastAuthor === "agent" && latest === seenThrough);
      if (seenEl.hidden) return;
      var anchor = typingEl.parentNode === threadEl ? typingEl : null;
      if (seenEl.parentNode !== threadEl || seenEl.nextSibling !== anchor) threadEl.insertBefore(seenEl, anchor);
      keepBottom();
    }

    function setTyping(show) {
      typingEl.hidden = !show;
      keepTypingLast();
      if (show && stick) keepBottom();
    }

    function keepTypingLast() {
      if (typingEl.parentNode && threadEl.lastChild !== typingEl) threadEl.appendChild(typingEl);
    }

    function keepBottom() {
      if (stick) threadEl.scrollTop = threadEl.scrollHeight;
    }

    // An emailed link names a message (#message-N): show that one; otherwise
    // the latest. Images that load later grow the thread, so re-pin on load.
    function scrollToTarget() {
      var target = window.location.hash && document.getElementById(window.location.hash.slice(1));
      if (target && threadEl.contains(target)) {
        stick = false;
        target.scrollIntoView({ block: "nearest" });
      } else {
        keepBottom();
      }
      window.addEventListener("load", keepBottom);
    }

    return {
      id: id,
      destroy: function () {
        destroyed = true;
        clearInterval(timer);
        if (socket) socket.close();
        reply.destroy();
      }
    };
  }

  // Images inline as thumbnails, audio as native controls, everything else as
  // a link — all at the engine's gated attachment route.
  function appendAttachments(bubble, attachments, onImageLoad) {
    if (!attachments || !attachments.length) return;
    var wrap = el("div", { class: "atts" });
    attachments.forEach(function (att) {
      if (att.audio) {
        var audio = el("audio", { class: "att-audio", preload: "metadata", src: att.url, "aria-label": att.name });
        audio.controls = true;
        wrap.appendChild(audio);
        return;
      }
      var link = el("a", { href: att.url, target: "_blank", rel: "noopener" });
      if (att.image) {
        link.className = "att-img";
        var img = el("img", { src: att.url, alt: att.name, loading: "lazy" });
        img.addEventListener("load", onImageLoad);
        link.appendChild(img);
      } else {
        link.className = "att-file";
        link.textContent = att.name;
      }
      wrap.appendChild(link);
    });
    bubble.appendChild(wrap);
  }

  // --- The composer ----------------------------------------------------------

  // One bordered box, like the visitor widget: the reply on top, a toolbar
  // below with the paperclip and recorder on the left and send on the right.
  // options.send(formData) posts it and resolves to the API response; a 422
  // shows its errors above the box and keeps the draft.
  function composer(container, options) {
    var form = el("form", { class: "reply" });
    var textarea = el("textarea", { name: "body", rows: "2", placeholder: options.placeholder });
    textarea.required = !config.attachments;
    var errors = el("p", { class: "flash alert", role: "alert" });
    errors.hidden = true;
    var tools = el("div", { class: "reply-tools" });
    var send = el("button", { type: "submit", class: "send", "aria-label": strings.send, title: strings.send });
    // Paper airplane (Heroicons, MIT) — same icon as the widget.
    send.appendChild(svgIcon(18, [["path", { fill: "currentColor",
      d: "M3.478 2.404a.75.75 0 0 0-.926.941l2.432 7.905H13.5a.75.75 0 0 1 0 1.5H4.984l-2.432 " +
         "7.905a.75.75 0 0 0 .926.94 60.519 60.519 0 0 0 18.445-8.986.75.75 0 0 0 0-1.218A60.517 " +
         "60.517 0 0 0 3.478 2.404Z" }]]));
    form.append(textarea, el("div", { class: "reply-toolbar" }, [tools, send]));
    container.append(errors, form);

    var files = config.attachments ? attachmentControls(form, tools) : null;
    var lastTypingSentAt = 0;

    var autogrow = function () {
      textarea.style.height = "auto";
      textarea.style.height = Math.min(textarea.scrollHeight, 160) + "px";
    };
    textarea.addEventListener("input", function () {
      autogrow();
      if (!options.typing || !textarea.value.trim()) return;
      var now = Date.now();
      if (now - lastTypingSentAt < 3000) return;
      lastTypingSentAt = now;
      options.typing();
    });
    textarea.addEventListener("keydown", function (event) {
      if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
        event.preventDefault();
        form.requestSubmit();
      }
    });

    form.addEventListener("submit", function (event) {
      event.preventDefault();
      var body = textarea.value.trim();
      var picked = files ? files.list() : [];
      if (!body && !picked.length) return;

      var data = new FormData();
      data.append("body", body);
      picked.forEach(function (file) { data.append("files[]", file, file.name || "voice-message.webm"); });
      send.disabled = true;
      options.send(data).then(function (response) {
        send.disabled = false;
        if (response.ok) {
          textarea.value = "";
          autogrow();
          errors.hidden = true;
          if (files) files.clear();
        } else {
          showErrors(response.data && response.data.errors);
        }
        textarea.focus();
      }).catch(function () { send.disabled = false; });
    });

    if (options.autofocus) textarea.focus();
    autogrow();

    function showErrors(list) {
      errors.textContent = (list && list.length ? list : ["Error"]).join(" ");
      errors.hidden = false;
    }

    return { destroy: function () { if (files) files.destroy(); } };
  }

  // The paperclip, the file chips at the top of the box and the voice
  // recorder. Files are kept here, not in a file input's FileList, so the form
  // can send them through fetch and clear them after.
  function attachmentControls(form, tools) {
    var picked = [];
    var input = el("input", { type: "file", class: "reply-file", "aria-label": strings.attach });
    input.multiple = true;
    input.hidden = true;
    form.appendChild(input);

    var button = el("button", { type: "button", class: "attach", "aria-label": strings.attach, title: strings.attach });
    // Paperclip (Heroicons, MIT) — same icon as the widget.
    button.appendChild(svgIcon(18, [["path", { fill: "none", stroke: "currentColor",
      "stroke-width": "1.7", "stroke-linecap": "round", "stroke-linejoin": "round",
      d: "M18.4 8.6 9.9 17a3.5 3.5 0 0 1-5-5l8.5-8.4a2.3 2.3 0 0 1 3.3 3.3l-8.5 8.4a1.1 1.1 0 0 1-1.6-1.6l7.8-7.8" }]]));
    button.addEventListener("click", function () { input.click(); });
    tools.appendChild(button);

    var chips = el("div", { class: "chips" });
    chips.hidden = true;
    form.insertBefore(chips, form.firstChild);

    input.addEventListener("change", function () {
      picked = picked.concat(Array.prototype.slice.call(input.files));
      input.value = "";
      render();
    });

    var recorder = recordingSupported() ? audioRecorder(form, tools, function (file) {
      picked.push(file);
      render();
    }) : null;

    function render() {
      chips.textContent = "";
      chips.hidden = picked.length === 0;
      picked.forEach(function (file, index) {
        var remove = el("button", { type: "button", class: "chip-x", "aria-label": "Remove file" });
        remove.textContent = "×";
        remove.addEventListener("click", function () {
          picked.splice(index, 1);
          render();
        });
        chips.appendChild(el("span", { class: "chip" }, [
          el("span", { class: "chip-name", text: file.name || "voice-message.webm" }), remove
        ]));
      });
    }

    return {
      list: function () { return picked.slice(); },
      clear: function () { picked = []; render(); },
      destroy: function () { if (recorder) recorder.cancel(); }
    };
  }

  function audioRecorder(form, tools, onFile) {
    var recorder = null;
    var stream = null;
    var chunks = [];
    var startedAt = 0;
    var timer = null;
    var cancelled = false;

    var recordButton = el("button", { type: "button", class: "attach record",
                                      "aria-label": strings.record_audio, title: strings.record_audio });
    recordButton.appendChild(svgIcon(18, [["path", { fill: "none", stroke: "currentColor",
      "stroke-width": "1.8", "stroke-linecap": "round", "stroke-linejoin": "round",
      d: "M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3ZM5 11a7 7 0 0 0 14 0M12 18v3M8.5 21h7" }]]));
    tools.appendChild(recordButton);

    var time = el("span");
    var status = el("span", { class: "recording-status", "aria-live": "polite" }, [
      el("span", { class: "recording-dot" }), el("span", { class: "recording-rec", text: "REC" }), time
    ]);
    var cancel = el("button", { type: "button", "aria-label": strings.cancel_recording, title: strings.cancel_recording });
    cancel.appendChild(svgIcon(15, [["path", { fill: "none", stroke: "currentColor",
      "stroke-width": "2", "stroke-linecap": "round", d: "M6 6l12 12M18 6 6 18" }]]));
    var stop = el("button", { type: "button", class: "stop-recording",
                              "aria-label": strings.stop_recording, title: strings.stop_recording });
    stop.appendChild(svgIcon(18, [["rect", { x: "5", y: "5", width: "14", height: "14", rx: "2",
      fill: "currentColor" }]]));
    var bar = el("div", { class: "recording" }, [status, el("div", { class: "recording-actions" }, [cancel, stop])]);
    bar.hidden = true;
    tools.appendChild(bar);
    var sendButton = form.querySelector(".send");

    recordButton.addEventListener("click", start);
    stop.addEventListener("click", function () {
      if (recorder && recorder.state !== "inactive") recorder.stop();
    });
    cancel.addEventListener("click", cancelRecording);

    function start() {
      if (recorder) return;
      recordButton.disabled = true;
      navigator.mediaDevices.getUserMedia({ audio: true })
        .then(function (mediaStream) {
          var options = preferredAudioOptions();
          chunks = [];
          cancelled = false;
          stream = mediaStream;
          try {
            recorder = options ? new MediaRecorder(mediaStream, options) : new MediaRecorder(mediaStream);
          } catch (e) {
            stopTracks();
            throw e;
          }
          recorder.addEventListener("dataavailable", function (event) {
            if (event.data && event.data.size) chunks.push(event.data);
          });
          recorder.addEventListener("stop", finish);
          recorder.start();
          startedAt = Date.now();
          recordButton.classList.add("recording-on");
          form.classList.add("is-recording");
          if (sendButton) sendButton.disabled = true;
          bar.hidden = false;
          tick();
          timer = setInterval(tick, 500);
        })
        .catch(function (error) {
          recordButton.disabled = false;
          var denied = error && (error.name === "NotAllowedError" || error.name === "SecurityError");
          alert(denied ? strings.microphone_denied : strings.microphone_error);
        });
    }

    function finish() {
      var mimeType = (recorder && recorder.mimeType) || "audio/webm";
      stopTracks();
      clearInterval(timer);
      timer = null;
      bar.hidden = true;
      recordButton.disabled = false;
      recordButton.classList.remove("recording-on");
      form.classList.remove("is-recording");
      if (sendButton) sendButton.disabled = false;
      if (!cancelled && chunks.length) onFile(audioFile(chunks, mimeType));
      recorder = null;
      chunks = [];
    }

    function cancelRecording() {
      cancelled = true;
      if (recorder && recorder.state !== "inactive") recorder.stop();
    }

    function tick() {
      var elapsed = formatDuration(Date.now() - startedAt);
      time.textContent = elapsed;
      status.setAttribute("aria-label", (strings.recording || "%{time}").replace("%{time}", elapsed));
    }

    function stopTracks() {
      if (!stream) return;
      stream.getTracks().forEach(function (track) { track.stop(); });
      stream = null;
    }

    return { cancel: cancelRecording };
  }

  // A page's Permissions-Policy can forbid the microphone, and then asking for
  // it only fails. Chromium alone enforces that header, and alone can be asked.
  function recordingSupported() {
    var policy = document.permissionsPolicy || document.featurePolicy;
    if (policy && policy.allowsFeature && !policy.allowsFeature("microphone")) return false;
    return !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia && window.MediaRecorder);
  }

  function preferredAudioOptions() {
    var types = ["audio/webm;codecs=opus", "audio/webm", "audio/mp4", "audio/ogg;codecs=opus"];
    if (!window.MediaRecorder || !MediaRecorder.isTypeSupported) return null;
    for (var i = 0; i < types.length; i++) {
      if (MediaRecorder.isTypeSupported(types[i])) return { mimeType: types[i] };
    }
    return null;
  }

  function audioFile(chunks, mimeType) {
    var blob = new Blob(chunks, { type: mimeType });
    var name = "voice-message-" + new Date().toISOString().replace(/[:.]/g, "-") + "." + audioExtension(mimeType);
    try {
      return new File([blob], name, { type: mimeType });
    } catch (e) {
      blob.name = name;
      return blob;
    }
  }

  function audioExtension(mimeType) {
    if (/mp4|mpeg|m4a/.test(mimeType)) return "m4a";
    if (/ogg/.test(mimeType)) return "ogg";
    return "webm";
  }

  function formatDuration(ms) {
    var seconds = Math.max(0, Math.floor(ms / 1000));
    var minutes = Math.floor(seconds / 60);
    seconds = seconds % 60;
    return minutes + ":" + (seconds < 10 ? "0" : "") + seconds;
  }

  // --- Tab title and desktop alerts ------------------------------------------

  // Polls the inbox token on every page, in the background too (slower): the
  // tab title carries the count of unread visitor messages, "(3) Inbox", and
  // a new one raises a desktop notification while the tab isn't in front.
  // check() polls now; listen(fn) gets every token response; onOpen(fn)
  // replaces what clicking a notification does (the list opens in place).
  // Stops for good once the host swaps the page out (Turbo Drive), so it
  // never retitles or polls from a page that isn't the inbox.
  function inboxAlerts(root) {
    var baseTitle = document.title.replace(/^\(\d+\+?\) /, "");
    var known = null; // when the newest unread message seen or announced was written
    var listeners = [];
    var open = function (id) { window.location.assign(urlFor({ conversation_id: id })); };
    var timer = null;

    var onVisible = function () {
      if (!document.hidden) check();
    };
    document.addEventListener("visibilitychange", onVisible);

    function stopped() {
      if (root.isConnected) return false;
      clearTimeout(timer);
      document.removeEventListener("visibilitychange", onVisible);
      return true;
    }

    function schedule() {
      clearTimeout(timer);
      timer = setTimeout(function () { check(); }, document.hidden ? HIDDEN_POLL_MS : POLL_MS);
    }

    function check() {
      if (stopped()) return Promise.resolve();
      schedule();
      return api("GET", "/token").then(function (response) {
        if (!response.ok || stopped()) return;
        update(response.data);
        listeners.forEach(function (listener) { listener(response.data); });
      }).catch(ignore);
    }

    function update(data) {
      var unread = data.unread || 0;
      document.title = (unread > 0 ? "(" + (unread > 99 ? "99+" : unread) + ") " : "") + baseTitle;

      var latest = data.latest;
      // Fixed-width UTC times, so they compare as text.
      var at = latest ? latest.at : "";
      if (known !== null && at > known && notificationsOn() && (document.hidden || !document.hasFocus())) {
        notify(latest);
      }
      if (known === null || at > known) known = at;
    }

    function notify(latest) {
      var title = (strings.new_message_from || "%{name}").replace("%{name}", function () { return latest.name; });
      try {
        var notification = new Notification(title, {
          body: latest.preview || "", tag: "livechat-" + latest.conversation_id
        });
        notification.onclick = function () {
          window.focus();
          notification.close();
          open(latest.conversation_id);
        };
      } catch (e) { /* some browsers only notify from a service worker */ }
    }

    check();
    return {
      check: check,
      listen: function (listener) { listeners.push(listener); },
      onOpen: function (fn) { open = fn; }
    };
  }

  function notificationsOn() {
    if (!("Notification" in window) || Notification.permission !== "granted") return false;
    try { return window.localStorage.getItem(NOTIFY_KEY) === "1"; } catch (e) { return false; }
  }

  // The agent's opt-in, kept per browser. Hidden where the browser has no
  // notifications or the agent blocked them for this site.
  function notifyToggle() {
    if (!("Notification" in window) || Notification.permission === "denied") return null;
    var box = el("input", { type: "checkbox" });
    box.checked = notificationsOn();
    var label = el("label", { class: "notify-toggle" }, [box, " " + strings.notify]);
    var store = function (on) {
      try { window.localStorage.setItem(NOTIFY_KEY, on ? "1" : "0"); } catch (e) { /* storage off */ }
    };
    box.addEventListener("change", function () {
      if (!box.checked || Notification.permission === "granted") return store(box.checked);
      Notification.requestPermission().then(function (permission) {
        box.checked = permission === "granted";
        store(box.checked);
        if (permission === "denied") label.remove();
      });
    });
    return label;
  }

  // --- Links in messages ------------------------------------------------------

  // Text, with web addresses and emails as links. Built from text nodes and
  // anchors only, never HTML, and only http(s) and mailto hrefs come out.
  // The same rules as the widget's.
  var LINK_PATTERN = /\b(?:https?:\/\/|www\.)[^\s<>"]+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/gi;

  function linkify(parent, text) {
    var index = 0;
    var match;
    LINK_PATTERN.lastIndex = 0;
    while ((match = LINK_PATTERN.exec(text))) {
      var found = trimLink(match[0]);
      var href = linkHref(found);
      if (!href) continue;
      if (match.index > index) parent.appendChild(document.createTextNode(text.slice(index, match.index)));
      var link = el("a", { class: "msg-link", href: href, text: found });
      if (href.indexOf("mailto:") !== 0) {
        link.target = "_blank";
        link.rel = "noopener noreferrer";
      }
      parent.appendChild(link);
      index = match.index + found.length;
      LINK_PATTERN.lastIndex = index;
    }
    if (index < text.length) parent.appendChild(document.createTextNode(text.slice(index)));
  }

  // Sentence punctuation after a link isn't part of it, nor is a closing
  // bracket the link never opened: "(see https://x.com/a)" links x.com/a.
  function trimLink(url) {
    while (url.length) {
      var last = url.charAt(url.length - 1);
      var pair = { ")": "(", "]": "[", "}": "{" }[last];
      if (".,;:!?'\"*_".indexOf(last) !== -1 ||
          (pair && url.split(pair).length < url.split(last).length)) {
        url = url.slice(0, -1);
      } else {
        break;
      }
    }
    return url;
  }

  function linkHref(text) {
    if (/^https?:\/\/[^/?#.]+\.[^/?#]/i.test(text)) return text;
    if (/^www\.[^/?#.]+\.[^/?#]/i.test(text)) return "https://" + text;
    if (text.indexOf("@") > 0 && !/^[a-z]+:/i.test(text)) return "mailto:" + text;
    return null;
  }

  // --- Plumbing --------------------------------------------------------------

  // Every request to the inbox API. Writes carry the CSRF token from the
  // config block. A response that is not JSON is not the API answering — a
  // host's login redirect after the session expired, or an error page — so
  // reload and let the server say what it says to a full page load.
  function api(method, path, body) {
    var headers = { Accept: "application/json" };
    if (method !== "GET") headers["X-CSRF-Token"] = config.csrf_token;
    return fetch(config.api + path, {
      method: method, headers: headers, body: body, credentials: "same-origin"
    }).then(function (response) {
      if (response.status === 204) return { ok: true, status: 204, data: null };
      var type = response.headers.get("content-type") || "";
      if (response.redirected || type.indexOf("application/json") === -1) return reloadOnce();
      return response.json().then(function (data) {
        // Signed out (401/403), or a 422 that is not a validation error: the
        // CSRF token went stale, and a fresh page carries a fresh one.
        var stale = response.status === 422 && !(data && data.errors);
        if (response.status === 401 || response.status === 403 || stale) return reloadOnce();
        return { ok: response.ok, status: response.status, data: data };
      });
    });
  }

  // Reload, but never in a loop: the page itself may render fine while the
  // API keeps failing (an error page from a proxy, a host rescue_from). After
  // one reload in a minute, the failure is left to the next poll.
  function reloadOnce() {
    var key = "livechat:inbox-reloaded-at";
    var last = 0;
    try { last = parseInt(window.sessionStorage.getItem(key), 10) || 0; } catch (e) { /* storage off */ }
    if (Date.now() - last > 60000) {
      try { window.sessionStorage.setItem(key, String(Date.now())); } catch (e) { /* storage off */ }
      window.location.reload();
    }
    return Promise.reject(new Error("Not an inbox API response"));
  }

  function stateFromUrl() {
    var params = new URLSearchParams(window.location.search);
    return {
      status: params.get("status") || "open",
      q: params.get("q") || "",
      site: params.get("site") || "",
      offset: parseInt(params.get("offset"), 10) || 0,
      conversation_id: params.get("conversation_id") || null
    };
  }

  function urlFor(target) {
    return config.inbox_path + query({
      status: target.status === "open" ? null : target.status,
      q: target.q, site: target.site, offset: target.offset || null, conversation_id: target.conversation_id
    });
  }

  function query(params) {
    var parts = [];
    Object.keys(params).forEach(function (key) {
      var value = params[key];
      if (value === null || value === undefined || value === "") return;
      parts.push(encodeURIComponent(key) + "=" + encodeURIComponent(value));
    });
    return parts.length ? "?" + parts.join("&") : "";
  }

  // Builds an element. Every value lands as an attribute or as text, so a
  // visitor's name, message or filename can never become markup.
  function el(tag, attrs, children) {
    var node = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (key) {
      var value = attrs[key];
      if (value === null || value === undefined) return;
      if (key === "text") node.textContent = value;
      else if (key === "class") node.className = value;
      else node.setAttribute(key, value);
    });
    (children || []).forEach(function (child) {
      node.appendChild(typeof child === "string" ? document.createTextNode(child) : child);
    });
    return node;
  }

  // An icon built as nodes, never parsed from markup, so a host that enforces
  // Trusted Types (which refuse innerHTML) can run the inbox.
  function svgIcon(size, shapes) {
    var ns = "http://www.w3.org/2000/svg";
    var svg = document.createElementNS(ns, "svg");
    var attrs = { viewBox: "0 0 24 24", width: String(size), height: String(size), "aria-hidden": "true" };
    Object.keys(attrs).forEach(function (name) { svg.setAttribute(name, attrs[name]); });
    shapes.forEach(function (shape) {
      var node = document.createElementNS(ns, shape[0]);
      Object.keys(shape[1]).forEach(function (name) { node.setAttribute(name, shape[1][name]); });
      svg.appendChild(node);
    });
    return svg;
  }

  // Agents have no avatar images (no foreign key to host users): initials in
  // a circle whose color is fixed by the label, the full label as a tooltip.
  function avatar(label) {
    var words = String(label).split(/\s+/).filter(Boolean).slice(0, 2);
    var initials = words.map(function (word) { return word.charAt(0); }).join("").toUpperCase() ||
                   String(label).slice(0, 2).toUpperCase();
    var sum = 0;
    var bytes = new TextEncoder().encode(String(label));
    for (var i = 0; i < bytes.length; i++) sum += bytes[i];
    return el("span", { class: "avatar color-" + (sum % 6), title: label, text: initials });
  }

  function timeAgo(iso) {
    if (!iso || !window.Intl || !Intl.RelativeTimeFormat) return "";
    var seconds = (new Date(iso).getTime() - Date.now()) / 1000;
    var units = [["year", 31536000], ["month", 2592000], ["week", 604800], ["day", 86400],
                 ["hour", 3600], ["minute", 60], ["second", 1]];
    var format;
    try {
      format = new Intl.RelativeTimeFormat(config.locale, { numeric: "auto" });
    } catch (e) {
      format = new Intl.RelativeTimeFormat("en", { numeric: "auto" });
    }
    for (var i = 0; i < units.length; i++) {
      if (Math.abs(seconds) >= units[i][1] || units[i][0] === "second") {
        return format.format(Math.round(seconds / units[i][1]), units[i][0]);
      }
    }
    return "";
  }

  function ignore() { /* a transient network error: the next tick retries */ }

  // A tiny Action Cable client over the native WebSocket protocol — no
  // @rails/actioncable dependency, no build step. It opens only when the API
  // handed over a signed stream (push turned on); otherwise polling alone
  // carries the page. The broadcast is a nudge with no payload: on any data
  // message we just run onNudge, which refetches through the gated API.
  function openCable(cable, onNudge) {
    if (!cable || !cable.url || !cable.stream || !window.WebSocket) return null;

    var identifier = JSON.stringify({ channel: "Livechat::StreamChannel", signed_stream: cable.stream });
    var socket;
    try {
      var proto = location.protocol === "https:" ? "wss://" : "ws://";
      socket = new WebSocket(proto + location.host + cable.url, ["actioncable-v1-json"]);
    } catch (e) {
      return null; // polling still covers the page
    }
    socket.onmessage = function (event) {
      var data;
      try { data = JSON.parse(event.data); } catch (e) { return; }
      if (data.type === "welcome") {
        socket.send(JSON.stringify({ command: "subscribe", identifier: identifier }));
      } else if (data.message) {
        onNudge();
      }
    };
    return socket;
  }
})();
