/*
 * livechat widget — self-contained, no framework, no build step.
 *
 * Reads its config from the <script type="application/json"
 * data-livechat-config> the server renders — re-read on every render so a
 * Turbo visit always reflects the current page's config.
 *
 * Transport is polling, on purpose: it needs nothing from the host app — no
 * Action Cable client, no Turbo, no websocket route. ~4s while the panel is
 * open, ~30s in the background for the launcher badge, and nothing at all
 * for a guest who has never written (there is no thread to poll). Paused
 * whenever the tab is hidden.
 *
 * Turbo Drive swaps the <body>, taking our DOM with it; render() re-mounts
 * on every turbo:load and restores the open panel from sessionStorage.
 */
(function () {
  "use strict";

  var config = readConfig();
  if (!config || window.__livechatLoaded) return;
  window.__livechatLoaded = true;

  var Z = 2147482000;
  var OPEN_POLL_MS = 4000;
  var HASH = "#livechat";
  var CLOSED_POLL_MS = 30000;

  var root = null;
  var listEl = null;
  var badgeEl = null;
  var launcherEl = null;
  var launcherGreetingEl = null;
  var greeted = false; // closed the launcher greeting, or opened the chat, this session
  var formEl = null;
  var honeypotEl = null;
  var inputEl = null;
  var emailRowEl = null;
  var errorEl = null;
  var fileInputEl = null;
  var filesBarEl = null;
  var typingEl = null;
  var recordBtnEl = null;
  var recordingBarEl = null;
  var recordingTimeEl = null;
  // Files the visitor has picked but not yet sent. Sent as multipart; kept
  // out of the JSON path so a text-only message stays a plain JSON POST.
  var pendingFiles = [];
  var mediaRecorder = null;
  var recordingStream = null;
  var recordingChunks = [];
  var recordingStartedAt = 0;
  var recordingTimer = null;
  var recordingCancelled = false;
  var isOpen = false;
  // Inline: the chat is part of the page (a [data-livechat-chat] element,
  // from livechat_chat or the engine's chat page) instead of floating over it.
  // Always open, never a modal, no launcher. Decided on every render, since a
  // Turbo visit can move between a page with the element and one without.
  var inline = false;
  var lastFocused = null;
  var expandBtnEl = null;
  // Desktop-only: a bigger panel, remembered across Turbo visits. Never
  // applied on phones, where the panel is already full-screen.
  var expanded = false;
  // On phones the panel is a full-screen modal (focus trapped, page scroll
  // locked); on desktop it stays a non-modal popover you can chat alongside.
  var mobileModal = window.matchMedia ? window.matchMedia("(max-width: 480px)") : null;
  var prefersDark = window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;
  var savedBodyStyle = null; // body's style while the mobile scroll lock is on
  var savedHtmlStyle = null;
  var savedScrollY = 0;
  var lastTouchY = 0;
  // The id of the newest message actually RENDERED into the list — never
  // advanced by background polls, so reopening the panel refetches exactly
  // the messages it hasn't shown yet.
  var lastRenderedId = 0; // the id to poll after
  var shownIds = {}; // ids already in the list: a poll may repeat some
  var lastAuthorKey = null; // grouping: show the author header only on change
  var lastAuthor = null; // who wrote the newest rendered message
  var seenThrough = null; // the newest visitor message an agent has read
  var seenEl = null;
  var hasThread = false;
  var hasEmail = false;
  var threadKnown = false; // the server has said whether there is a thread
  var guestEmailEl = null;
  var asksEmail = false; // the composer shows the email field
  var emailDemanded = false; // the server refused a message for want of one
  var emailToConfirm = null;
  var sending = false;
  var pollTimer = null;
  var fetching = false;
  var pollAgain = false; // a poll was asked for while one was in flight
  var lastTypingSentAt = 0;
  // Action Cable (opt-in). The widget learns its signed stream from the poll
  // response — a per-conversation token it never has to guess — and opens a
  // socket that nudges it to poll the instant a reply lands. cableDisabled
  // latches on a rejected subscription so we fall back to polling for good.
  var cableSocket = null;
  var cableStream = null;
  var cableDisabled = false;

  function ready(fn) {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", fn);
    } else {
      fn();
    }
  }

  ready(function () {
    expanded = sessionGet("livechat_expanded") === "1";
    document.addEventListener("keydown", function (event) {
      if (event.key === "Escape" && isOpen) closePanel();
    });
    document.addEventListener("click", handleOpenerClick, true);
    document.addEventListener("visibilitychange", function () {
      if (!document.hidden && mayHaveThread()) poll();
      schedulePoll();
    });

    render();
    document.addEventListener("turbo:load", render);
    followColorScheme();
    window.addEventListener("hashchange", openFromHash);

    window.Livechat = { open: openPanel, close: closePanel };
  });

  function readConfig() {
    var el = document.querySelector("script[data-livechat-config]");
    if (!el) return null;
    try {
      return JSON.parse(el.textContent);
    } catch (e) {
      return null;
    }
  }

  function render() {
    config = readConfig() || config;
    injectStyles();
    mount();
    applyColorScheme();
    applyBrandColor();
    applyExpanded(); // a Turbo swap makes a fresh root — restore the size class
    syncOpenerBadges(); // a Turbo visit brings fresh openers — restamp them

    if (inline) {
      // The page is the chat. The popover's remembered open state is left
      // alone: it belongs to the floating panel on other pages.
      showPanel();
    } else if (sessionGet("livechat_open") === "1") {
      // Still open from the last page, so not openPanel(): nobody opened it.
      showPanel();
      inputEl.focus();
    } else {
      // One initial fetch decides everything: thread or not, badge count.
      // Skipped when embed.js knows this browser never wrote.
      if (mayHaveThread()) poll();
      schedulePoll();
    }
    openFromHash();
    syncLauncherGreeting();
  }

  // A link to "#livechat" opens the panel: a plain href that works in any
  // CMS or Markdown page, where a data attribute can't be added. A link to
  // this page opens it in place; a link from another page opens it on
  // arrival. The hash is dropped afterwards, so Back and a reload don't
  // keep reopening it.
  function handleOpenerClick(event) {
    if (!event.target || !event.target.closest) return;
    var opener = event.target.closest("[data-livechat-open]");
    if (opener) {
      event.preventDefault();
      event.stopPropagation();
      openPanel(opener.getAttribute("data-livechat-message"));
      return;
    }
    var link = event.target.closest("a[href]");
    if (!link || link.hash !== HASH || link.href.split("#")[0] !== window.location.href.split("#")[0]) return;
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    event.stopPropagation();
    openPanel();
  }

  function openFromHash() {
    if (inline || window.location.hash !== HASH) return;
    history.replaceState(history.state, "", window.location.pathname + window.location.search);
    openPanel();
  }

  // --- mounting ---------------------------------------------------------------

  function mount() {
    var host = document.querySelector("[data-livechat-chat]");
    var parent = host || document.body;
    if (root && root.parentNode === parent && document.body.contains(root)) return;

    isOpen = false;
    lastRenderedId = 0;
    shownIds = {};
    lastAuthorKey = null;
    lastAuthor = null;
    seenEl = null;
    // A Turbo body swap removes the panel without closePanel() running; the
    // documentElement (and any scroll lock on it) survives the swap.
    unlockScroll();
    unbindViewport();
    // A restored Turbo snapshot carries a lifeless copy of the last root. Two
    // roots would share every id, and lookups by id would find the copy.
    var stale = document.querySelectorAll("#lvc-root");
    for (var i = 0; i < stale.length; i++) stale[i].remove();

    inline = !!host;
    badgeEl = null;
    launcherEl = null;
    launcherGreetingEl = null;
    root = document.createElement("div");
    root.id = "lvc-root";
    if (config.rtl) root.setAttribute("dir", "rtl");
    if (inline) {
      root.className = "lvc-inline";
    } else if (!config.launcher) {
      // No launcher bubble to clear — the panel sits in the corner instead of
      // hovering 66px above nothing.
      root.className = "lvc-no-launcher";
    }

    if (config.launcher && !inline) root.appendChild(buildLauncher());
    parent.appendChild(root);
  }

  // Light or dark as the page is, not as the system is: an app with its own
  // theme switch can differ from the system. Every such app marks its theme
  // differently (data-theme, a class), but `color-scheme` is where CSS says
  // which it is. A page that names neither or both leaves it to the system.
  function applyColorScheme() {
    if (!root || !root.parentNode) return;
    var declared = (getComputedStyle(root.parentNode).colorScheme || "").split(" ");
    var light = declared.indexOf("light") !== -1;
    var dark = declared.indexOf("dark") !== -1;
    if (light === dark) dark = !!(prefersDark && prefersDark.matches);
    root.classList.toggle("lvc-dark", dark);
  }

  // A theme switch changes an attribute on <html>, which outlives Turbo visits.
  function followColorScheme() {
    new MutationObserver(applyColorScheme).observe(document.documentElement, { attributes: true });
    if (prefersDark && prefersDark.addEventListener) prefersDark.addEventListener("change", applyColorScheme);
  }

  // config.accentColor rebrands the widget. Inline style properties on the
  // root outrank the stylesheet (including its dark tokens), so the
  // brand color holds in both themes; text flips black/white for contrast.
  function applyBrandColor() {
    if (!root || !config.accentColor) return;
    root.style.setProperty("--lvc-accent", config.accentColor);
    root.style.setProperty("--lvc-accent-text", contrastText(config.accentColor));
  }

  // Whichever of white and #111418 has the higher WCAG contrast ratio.
  function contrastText(color) {
    var hex = String(color).replace(/^#/, "");
    if (hex.length === 3) hex = hex.replace(/./g, function (c) { return c + c; });
    if (!/^[0-9a-fA-F]{6}$/.test(hex)) return "#fff";
    var channel = function (i) {
      var c = parseInt(hex.slice(i, i + 2), 16) / 255;
      return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
    };
    var luminance = 0.2126 * channel(0) + 0.7152 * channel(2) + 0.0722 * channel(4);
    var dark = 0.00686; // #111418
    return (luminance + 0.05) / (dark + 0.05) > 1.05 / (luminance + 0.05) ? "#111418" : "#fff";
  }

  // Icons are built as nodes, never parsed from markup: a page that enforces
  // Trusted Types refuses innerHTML, and the widget runs on the host's pages.
  // Everything an icon needs is inside these functions, because a panel
  // restored from the last page is built before the script reaches any value
  // assigned below this line.
  function svgIcon(size, attrs, shapes) {
    var ns = "http://www.w3.org/2000/svg";
    var svg = document.createElementNS(ns, "svg");
    setAttributes(svg, { viewBox: "0 0 24 24", width: String(size), height: String(size), "aria-hidden": "true" });
    setAttributes(svg, attrs);
    shapes.forEach(function (shape) {
      var node = document.createElementNS(ns, shape[0]);
      setAttributes(node, shape[1]);
      svg.appendChild(node);
    });
    return svg;
  }

  function setAttributes(node, attrs) {
    Object.keys(attrs).forEach(function (name) { node.setAttribute(name, attrs[name]); });
  }

  function buildLauncher() {
    var button = document.createElement("button");
    button.id = "lvc-launcher";
    button.type = "button";
    button.appendChild(svgIcon(26, { "class": "lvc-icon-chat" }, [["path", { fill: "currentColor",
      d: "M12 3C6.5 3 2 6.9 2 11.7c0 2.7 1.4 5.1 3.7 6.7-.1 1-.6 2.2-1.6 3.2-.2.2 0 .5.2.5 " +
         "1.9-.1 3.6-.9 4.7-1.7 1 .2 2 .3 3 .3 5.5 0 10-3.9 10-8.7S17.5 3 12 3z" }]]));
    button.appendChild(svgIcon(26, { "class": "lvc-icon-close" }, [["path", { fill: "none", stroke: "currentColor",
      "stroke-width": "2", "stroke-linecap": "round", d: "M6 6l12 12M18 6L6 18" }]]));

    badgeEl = document.createElement("span");
    badgeEl.id = "lvc-badge";
    badgeEl.hidden = true;
    // The count is in the button name instead (syncLauncher), where the
    // launcher can be found by what it shows.
    badgeEl.setAttribute("aria-hidden", "true");
    button.appendChild(badgeEl);
    launcherEl = button;
    syncLauncher();

    button.addEventListener("click", function () {
      if (isOpen) closePanel();
      else openPanel();
    });
    return button;
  }

  // The launcher closes the chat it opened, and says so.
  function syncLauncher() {
    if (!launcherEl) return;
    var name = isOpen ? config.labels.close : config.labels.launcher;
    root.classList.toggle("lvc-open", isOpen);
    launcherEl.title = name;
    if (!badgeEl.hidden) name += ", " + badgeEl.textContent + " " + config.labels.unreadAria;
    launcherEl.setAttribute("aria-label", name);
  }

  // config.launcher_greeting: who is there and what to ask, beside the launcher.
  // Two buttons, since a close button cannot sit inside the one that opens.
  function buildLauncherGreeting() {
    var greeting = document.createElement("div");
    greeting.id = "lvc-launcher-greeting";

    var open = document.createElement("button");
    open.type = "button";
    open.className = "lvc-greeting-open";
    if (config.avatarUrl) {
      var avatar = document.createElement("img");
      avatar.loading = "lazy"; // never fetched where the styles hide the greeting
      avatar.src = config.avatarUrl;
      avatar.alt = "";
      avatar.referrerPolicy = "no-referrer";
      avatar.addEventListener("error", function () { avatar.remove(); });
      open.appendChild(avatar);
    }
    var words = document.createElement("span");
    var who = document.createElement("span");
    who.className = "lvc-greeting-who";
    who.textContent = config.title;
    var text = document.createElement("span");
    text.className = "lvc-greeting-text";
    text.textContent = config.labels.launcherGreeting;
    words.appendChild(who);
    words.appendChild(text);
    open.appendChild(words);
    open.addEventListener("click", function () {
      launcherEl.focus(); // where focus returns when the panel closes
      openPanel(null, "greeting");
    });

    var close = document.createElement("button");
    close.type = "button";
    close.className = "lvc-greeting-close";
    close.setAttribute("aria-label", config.labels.close);
    close.textContent = "×";
    close.addEventListener("click", function () {
      launcherEl.focus();
      endLauncherGreeting();
    });

    greeting.appendChild(open);
    greeting.appendChild(close);
    return greeting;
  }

  // Someone with a conversation needs no introduction. It waits until that is
  // known, and never sends a request to find out.
  function syncLauncherGreeting() {
    if (!launcherEl) return;
    var shows = !!config.labels.launcherGreeting && threadIsKnown() && !hasThread && !isOpen &&
      !greeted && sessionGet("livechat_greeted") !== "1";
    if (shows === !!launcherGreetingEl) return;
    if (shows) {
      launcherGreetingEl = buildLauncherGreeting();
      root.insertBefore(launcherGreetingEl, launcherEl);
    } else {
      launcherGreetingEl.remove();
      launcherGreetingEl = null;
    }
  }

  function endLauncherGreeting() {
    if (!config.labels.launcherGreeting) return;
    greeted = true;
    sessionSet("livechat_greeted", "1");
    syncLauncherGreeting();
  }

  function buildPanel() {
    var panel = document.createElement("div");
    panel.id = "lvc-panel";
    panel.setAttribute("role", inline ? "region" : "dialog");
    panel.setAttribute("aria-label", config.appName);
    panel.addEventListener("keydown", trapFocus);

    var header = document.createElement("div");
    header.id = "lvc-header";
    var identity = document.createElement("div");
    identity.id = "lvc-identity";
    if (config.avatarUrl) {
      var avatar = document.createElement("img");
      avatar.id = "lvc-avatar";
      avatar.src = config.avatarUrl;
      avatar.alt = "";
      avatar.referrerPolicy = "no-referrer";
      avatar.addEventListener("error", function () { avatar.remove(); });
      identity.appendChild(avatar);
    }
    var titles = document.createElement("div");
    titles.id = "lvc-titles";
    var title = document.createElement("strong");
    title.textContent = config.title;
    var subtitle = document.createElement("span");
    subtitle.textContent = config.labels.replyTime;
    titles.appendChild(title);
    titles.appendChild(subtitle);
    identity.appendChild(titles);
    header.appendChild(identity);

    // Inline, the chat is the page: nothing to resize, open, or close.
    expandBtnEl = null;
    if (!inline) header.appendChild(buildActions());
    panel.appendChild(header);
    applyExpanded(); // set the panel size + the button's icon/label

    listEl = document.createElement("div");
    listEl.id = "lvc-list";
    listEl.setAttribute("role", "log");
    listEl.setAttribute("aria-live", "polite");
    // The opening greeting, styled as a support message so the panel reads
    // like a conversation that's already been warmly opened. From the team,
    // or from the person the host named in config.greeter: never an invented
    // one, and never a claim that they are online. It's client-only: never
    // stored, never shown in the agent's inbox.
    var greetingWho = document.createElement("div");
    greetingWho.className = "lvc-who lvc-who-agent";
    greetingWho.textContent = config.labels.greeter;
    listEl.appendChild(greetingWho);
    var greeting = document.createElement("div");
    greeting.className = "lvc-msg lvc-agent";
    greeting.textContent = config.labels.greeting;
    listEl.appendChild(greeting);
    typingEl = document.createElement("div");
    typingEl.className = "lvc-typing";
    typingEl.hidden = true;
    typingEl.textContent = config.labels.typing;
    listEl.appendChild(typingEl);
    panel.appendChild(listEl);

    errorEl = document.createElement("div");
    errorEl.id = "lvc-error";
    // The alert region exists before any text lands in it, so screen
    // readers announce the message instead of a silent visual update.
    errorEl.setAttribute("role", "alert");
    errorEl.hidden = true;
    panel.appendChild(errorEl);

    emailRowEl = buildEmailRow();
    panel.appendChild(emailRowEl);

    // The composer is one bordered box: the textarea on top, a toolbar row
    // (tools on the left, send on the right) below — so it reads as a single
    // control, not a textarea flanked by loose buttons.
    formEl = document.createElement("form");
    formEl.id = "lvc-form";

    // Pending-file chips sit at the top of the box, inside the border.
    if (config.attachments) {
      filesBarEl = document.createElement("div");
      filesBarEl.id = "lvc-files";
      filesBarEl.hidden = true;
      formEl.appendChild(filesBarEl);
    }

    inputEl = document.createElement("textarea");
    inputEl.id = "lvc-input";
    inputEl.rows = 1;
    inputEl.placeholder = config.labels.placeholder;
    inputEl.setAttribute("aria-label", config.labels.placeholder);
    inputEl.addEventListener("input", function () {
      autogrow();
      syncSend();
      noteTyping();
    });
    inputEl.addEventListener("keydown", function (event) {
      if (event.key === "Enter" && !event.shiftKey) {
        event.preventDefault();
        send();
      }
    });
    formEl.appendChild(inputEl);
    honeypotEl = buildHoneypot();
    formEl.appendChild(honeypotEl);

    var toolbar = document.createElement("div");
    toolbar.id = "lvc-toolbar";
    var tools = document.createElement("div");
    tools.id = "lvc-tools";

    // Attachments: a paperclip in the toolbar that opens the file picker.
    if (config.attachments) {
      fileInputEl = document.createElement("input");
      fileInputEl.type = "file";
      fileInputEl.multiple = true;
      fileInputEl.hidden = true;
      fileInputEl.addEventListener("change", function () {
        addFiles(fileInputEl.files);
        fileInputEl.value = ""; // let the same file be re-picked after removal
      });

      var attach = document.createElement("button");
      attach.type = "button";
      attach.id = "lvc-attach";
      attach.className = "lvc-tool";
      attach.setAttribute("aria-label", config.labels.attach);
      attach.title = config.labels.attach;
      // Paperclip (Heroicons, MIT).
      attach.appendChild(svgIcon(18, {}, [["path", { fill: "none", stroke: "currentColor",
        "stroke-width": "1.7", "stroke-linecap": "round", "stroke-linejoin": "round",
        d: "M18.4 8.6 9.9 17a3.5 3.5 0 0 1-5-5l8.5-8.4a2.3 2.3 0 0 1 3.3 3.3l-8.5 8.4a1.1 1.1 0 0 1-1.6-1.6l7.8-7.8" }]]));
      attach.addEventListener("click", function () { fileInputEl.click(); });
      tools.appendChild(attach);
      formEl.appendChild(fileInputEl);

      if (recordingSupported()) {
        recordBtnEl = document.createElement("button");
        recordBtnEl.type = "button";
        recordBtnEl.id = "lvc-record";
        recordBtnEl.className = "lvc-tool";
        recordBtnEl.setAttribute("aria-label", config.labels.recordAudio);
        recordBtnEl.title = config.labels.recordAudio;
        recordBtnEl.appendChild(svgIcon(18, {}, [["path", { fill: "none", stroke: "currentColor",
          "stroke-width": "1.8", "stroke-linecap": "round", "stroke-linejoin": "round",
          d: "M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3ZM5 11a7 7 0 0 0 14 0M12 18v3M8.5 21h7" }]]));
        recordBtnEl.addEventListener("click", startRecording);
        tools.appendChild(recordBtnEl);

        recordingBarEl = buildRecordingBar();
        tools.appendChild(recordingBarEl);
      }
    }
    toolbar.appendChild(tools);
    if (!config.authenticated) toolbar.appendChild(buildGuestEmail());

    var sendButton = document.createElement("button");
    sendButton.type = "submit";
    sendButton.id = "lvc-send";
    sendButton.setAttribute("aria-label", config.labels.send);
    sendButton.title = config.labels.send;
    // Paper airplane (Heroicons, MIT). CSS mirrors it for RTL.
    sendButton.appendChild(svgIcon(18, {}, [["path", { fill: "currentColor",
      d: "M3.478 2.404a.75.75 0 0 0-.926.941l2.432 7.905H13.5a.75.75 0 0 1 0 1.5H4.984l-2.432 " +
         "7.905a.75.75 0 0 0 .926.94 60.519 60.519 0 0 0 18.445-8.986.75.75 0 0 0 0-1.218A60.517 " +
         "60.517 0 0 0 3.478 2.404Z" }]]));
    var sendText = document.createElement("span");
    sendText.textContent = config.labels.send;
    sendButton.appendChild(sendText);
    toolbar.appendChild(sendButton);

    formEl.appendChild(toolbar);
    formEl.noValidate = true; // the browser's own messages are in its language, not the page's
    formEl.addEventListener("submit", function (event) {
      event.preventDefault();
      send();
    });

    panel.appendChild(formEl);
    syncGuestEmail();
    syncSend();

    return panel;
  }

  function buildActions() {
    var actions = document.createElement("div");
    actions.id = "lvc-actions";

    // Grow/shrink the desktop panel. Hidden on phones (already full-screen).
    expandBtnEl = document.createElement("button");
    expandBtnEl.type = "button";
    expandBtnEl.id = "lvc-expand";
    expandBtnEl.addEventListener("click", toggleExpand);
    actions.appendChild(expandBtnEl);

    // The same chat as a page of its own (config.chat_path), when there is one.
    if (config.chatUrl) {
      var page = document.createElement("a");
      page.id = "lvc-open-page";
      page.href = chatPageUrl();
      // A full load: the page has its own layout, not this one's.
      page.setAttribute("data-turbo", "false");
      page.setAttribute("aria-label", config.labels.openPage);
      page.title = config.labels.openPage;
      page.appendChild(pageIcon());
      // The chat moves to the page; the popover shouldn't reopen on the next one.
      page.addEventListener("click", function () { sessionSet("livechat_open", ""); });
      actions.appendChild(page);
    }

    var close = document.createElement("button");
    close.type = "button";
    close.id = "lvc-close";
    close.setAttribute("aria-label", config.labels.close);
    close.textContent = "\u00d7";
    close.addEventListener("click", closePanel);
    actions.appendChild(close);
    return actions;
  }

  // The engine's chat page doesn't run the host's locale switching, so the
  // link carries the widget's language along.
  function chatPageUrl() {
    if (!config.locale) return config.chatUrl;
    var separator = config.chatUrl.indexOf("?") === -1 ? "?" : "&";
    return config.chatUrl + separator + "locale=" + encodeURIComponent(config.locale);
  }

  // --- audio recording --------------------------------------------------------

  function buildRecordingBar() {
    var bar = document.createElement("div");
    bar.id = "lvc-recording";
    bar.hidden = true;

    var status = document.createElement("span");
    status.className = "lvc-recording-status";
    status.setAttribute("aria-live", "polite");
    var dot = document.createElement("span");
    dot.className = "lvc-recording-dot";
    var rec = document.createElement("span");
    rec.className = "lvc-recording-rec";
    rec.textContent = "REC";
    recordingTimeEl = document.createElement("span");
    recordingTimeEl.textContent = formatDuration(0);
    status.appendChild(dot);
    status.appendChild(rec);
    status.appendChild(recordingTimeEl);
    bar.appendChild(status);

    var actions = document.createElement("div");
    actions.className = "lvc-recording-actions";
    var cancel = document.createElement("button");
    cancel.type = "button";
    cancel.className = "lvc-recording-cancel";
    cancel.setAttribute("aria-label", config.labels.cancelRecording);
    cancel.title = config.labels.cancelRecording;
    cancel.appendChild(svgIcon(15, {}, [["path", { fill: "none", stroke: "currentColor",
      "stroke-width": "2", "stroke-linecap": "round", d: "M6 6l12 12M18 6 6 18" }]]));
    cancel.addEventListener("click", cancelRecording);
    var stop = document.createElement("button");
    stop.type = "button";
    stop.className = "lvc-recording-stop";
    stop.setAttribute("aria-label", config.labels.stopRecording);
    stop.title = config.labels.stopRecording;
    stop.appendChild(svgIcon(18, {}, [["rect", { x: "5", y: "5", width: "14", height: "14", rx: "2",
      fill: "currentColor" }]]));
    stop.addEventListener("click", stopRecording);
    actions.appendChild(cancel);
    actions.appendChild(stop);
    bar.appendChild(actions);
    return bar;
  }

  // A page's Permissions-Policy can forbid the microphone, and then asking for
  // it only fails. Chromium alone enforces that header, and alone can be asked.
  function recordingSupported() {
    var policy = document.permissionsPolicy || document.featurePolicy;
    if (policy && policy.allowsFeature && !policy.allowsFeature("microphone")) return false;
    return !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia && window.MediaRecorder);
  }

  function startRecording() {
    if (mediaRecorder) return;
    if (pendingFiles.length >= (config.maxAttachments || 5)) {
      showError(config.labels.attachmentError);
      return;
    }

    errorEl.hidden = true;
    if (recordBtnEl) recordBtnEl.disabled = true;
    navigator.mediaDevices.getUserMedia({ audio: true })
      .then(function (stream) {
        var options = preferredAudioOptions();
        recordingChunks = [];
        recordingCancelled = false;
        recordingStream = stream;
        try {
          mediaRecorder = options ? new MediaRecorder(stream, options) : new MediaRecorder(stream);
        } catch (e) {
          stopRecordingTracks();
          throw e;
        }
        mediaRecorder.addEventListener("dataavailable", function (event) {
          if (event.data && event.data.size) recordingChunks.push(event.data);
        });
        mediaRecorder.addEventListener("stop", finishRecording);
        mediaRecorder.start();
        recordingStartedAt = Date.now();
        showRecordingBar(true);
        tickRecording();
        recordingTimer = setInterval(tickRecording, 500);
      })
      .catch(function (error) {
        if (recordBtnEl) recordBtnEl.disabled = false;
        var denied = error && (error.name === "NotAllowedError" || error.name === "SecurityError");
        showError(denied ? config.labels.microphoneDenied : config.labels.microphoneError);
      });
  }

  function preferredAudioOptions() {
    var types = ["audio/webm;codecs=opus", "audio/webm", "audio/mp4", "audio/ogg;codecs=opus"];
    if (!window.MediaRecorder || !MediaRecorder.isTypeSupported) return null;
    for (var i = 0; i < types.length; i++) {
      if (MediaRecorder.isTypeSupported(types[i])) return { mimeType: types[i] };
    }
    return null;
  }

  function stopRecording() {
    if (mediaRecorder && mediaRecorder.state !== "inactive") mediaRecorder.stop();
  }

  function cancelRecording() {
    recordingCancelled = true;
    stopRecording();
  }

  function finishRecording() {
    var mimeType = (mediaRecorder && mediaRecorder.mimeType) || "audio/webm";
    stopRecordingTracks();
    clearInterval(recordingTimer);
    recordingTimer = null;
    showRecordingBar(false);
    if (recordBtnEl) recordBtnEl.disabled = false;

    if (!recordingCancelled && recordingChunks.length) {
      pendingFiles.push(audioFile(recordingChunks, mimeType));
      renderFiles();
    }
    mediaRecorder = null;
    recordingChunks = [];
  }

  function stopRecordingTracks() {
    if (!recordingStream) return;
    recordingStream.getTracks().forEach(function (track) { track.stop(); });
    recordingStream = null;
  }

  function showRecordingBar(show) {
    if (recordingBarEl) recordingBarEl.hidden = !show;
    if (recordBtnEl) recordBtnEl.classList.toggle("lvc-recording-on", show);
    if (formEl) formEl.classList.toggle("lvc-is-recording", show);
    var sendButton = formEl && formEl.querySelector("button[type=submit]");
    if (sendButton) sendButton.disabled = show;
  }

  function tickRecording() {
    if (!recordingTimeEl) return;
    var elapsed = formatDuration(Date.now() - recordingStartedAt);
    recordingTimeEl.textContent = elapsed;
    var status = recordingTimeEl.closest(".lvc-recording-status");
    if (status) status.setAttribute("aria-label", config.labels.recording.replace("%{time}", elapsed));
  }

  function formatDuration(ms) {
    var seconds = Math.max(0, Math.floor(ms / 1000));
    var minutes = Math.floor(seconds / 60);
    seconds = seconds % 60;
    return minutes + ":" + (seconds < 10 ? "0" : "") + seconds;
  }

  function audioFile(chunks, mimeType) {
    var blob = new Blob(chunks, { type: mimeType });
    var extension = audioExtension(mimeType);
    var name = "voice-message-" + new Date().toISOString().replace(/[:.]/g, "-") + "." + extension;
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

  // --- pending attachments ----------------------------------------------------

  function addFiles(fileList) {
    var room = Math.max(0, (config.maxAttachments || 5) - pendingFiles.length);
    for (var i = 0; i < fileList.length && i < room; i++) {
      pendingFiles.push(fileList[i]);
    }
    renderFiles();
  }

  function removeFile(index) {
    pendingFiles.splice(index, 1);
    renderFiles();
  }

  function clearFiles() {
    pendingFiles = [];
    renderFiles();
  }

  function renderFiles() {
    syncSend();
    if (!filesBarEl) return;
    filesBarEl.textContent = "";
    filesBarEl.hidden = pendingFiles.length === 0;
    pendingFiles.forEach(function (file, index) {
      var chip = document.createElement("span");
      chip.className = "lvc-chip";
      var name = document.createElement("span");
      name.className = "lvc-chip-name";
      name.textContent = file.name || "voice-message.webm";
      var remove = document.createElement("button");
      remove.type = "button";
      remove.className = "lvc-chip-x";
      remove.setAttribute("aria-label", config.labels.removeFile);
      remove.textContent = "\u00d7";
      remove.addEventListener("click", function () { removeFile(index); });
      chip.appendChild(name);
      chip.appendChild(remove);
      filesBarEl.appendChild(chip);
    });
  }

  // Guests only: one quiet row under the thread asking for an email, shown
  // once they have written and until they save one.
  function buildEmailRow() {
    var row = document.createElement("form");
    row.id = "lvc-email";
    row.setAttribute("aria-live", "polite"); // "we'll also reply by email" is a status
    row.hidden = true;

    var label = document.createElement("span");
    label.textContent = config.labels.emailPrompt;
    var input = document.createElement("input");
    input.type = "email";
    input.required = true;
    input.placeholder = config.labels.emailPlaceholder;
    input.setAttribute("aria-label", config.labels.emailPlaceholder);
    var save = document.createElement("button");
    save.type = "submit";
    save.textContent = config.labels.emailSave;
    save.setAttribute("aria-disabled", "true");
    input.addEventListener("input", function () {
      save.setAttribute("aria-disabled", String(!input.value.trim()));
    });

    row.appendChild(label);
    var controls = document.createElement("div");
    controls.appendChild(input);
    controls.appendChild(save);
    row.appendChild(controls);
    var trap = buildHoneypot();
    row.appendChild(trap);

    row.addEventListener("submit", function (event) {
      event.preventDefault();
      var payload = { email: input.value };
      if (trap.firstChild.value) payload.website = trap.firstChild.value;
      request("POST", "/email", payload).then(function (response) {
        if (response.ok) {
          hasEmail = true;
          label.textContent = config.labels.emailSaved;
          controls.remove();
        }
      });
    });
    return row;
  }

  // Guests only, with config.guest_email_required: part of the composer until
  // the first message is sent, so there is one form and one button.
  function buildGuestEmail() {
    var wrap = document.createElement("div");
    wrap.id = "lvc-guest-email";
    var label = document.createElement("label");
    label.htmlFor = "lvc-guest-email-input";
    label.textContent = config.labels.emailLabel;
    guestEmailEl = document.createElement("input");
    guestEmailEl.id = "lvc-guest-email-input";
    guestEmailEl.type = "email";
    guestEmailEl.name = "email";
    guestEmailEl.autocomplete = "email";
    guestEmailEl.required = true;
    guestEmailEl.placeholder = config.labels.emailPlaceholder;
    guestEmailEl.addEventListener("input", function () {
      if (!guestEmailEl.hasAttribute("aria-invalid")) return;
      guestEmailEl.removeAttribute("aria-invalid");
      errorEl.hidden = true;
    });
    wrap.appendChild(label);
    wrap.appendChild(guestEmailEl);
    return wrap;
  }

  // Not before we know there is no thread: a returning guest would see the
  // field come and go.
  function syncGuestEmail() {
    if (!formEl || !guestEmailEl) return;
    asksEmail = !config.authenticated && !hasThread &&
      (emailDemanded || (config.guestEmailRequired && threadIsKnown()));
    formEl.classList.toggle("lvc-asks-email", asksEmail);
    var rows = asksEmail ? 3 : 1;
    if (inputEl.rows === rows) return;
    inputEl.rows = rows;
    if (inputEl.offsetParent) autogrow(); // hidden, it would measure as nothing
  }

  // The message stays in the box, and the error says it was not sent: a guest
  // who presses Enter and leaves must not believe that it was.
  function askForEmail() {
    showError(config.labels.emailRequired);
    guestEmailEl.setAttribute("aria-invalid", "true");
    guestEmailEl.setAttribute("aria-describedby", "lvc-error");
    guestEmailEl.focus();
  }

  // Shows the address back, so that a typo can be seen.
  function confirmEmail() {
    var line = document.createElement("div");
    line.className = "lvc-system";
    line.textContent = config.labels.emailConfirmed.replace("%{email}", function () { return emailToConfirm; });
    listEl.appendChild(line);
    emailToConfirm = null;
    lastAuthorKey = null;
    keepTypingLast();
    scrollToBottom();
  }

  // A field no person sees or hears, positioned off-screen rather than
  // display:none, which some bots skip. A bot that fills every field it finds
  // fills this one too, and the server drops that request.
  function buildHoneypot() {
    var wrap = document.createElement("div");
    wrap.setAttribute("aria-hidden", "true");
    wrap.style.cssText = "position:absolute;left:-10000px;top:auto;width:1px;height:1px;overflow:hidden";
    var field = document.createElement("input");
    field.type = "text";
    field.name = "website";
    field.tabIndex = -1;
    field.autocomplete = "off";
    field.setAttribute("autocomplete", "off");
    // Password managers that fill in a whole profile would spring the trap.
    ["data-1p-ignore", "data-lpignore", "data-bwignore"].forEach(function (name) { field.setAttribute(name, "true"); });
    field.setAttribute("data-form-type", "other");
    wrap.appendChild(field);
    return wrap;
  }

  // Dimmed while there is nothing to send. Not the disabled attribute: a press,
  // or Enter in the email field, should still lead to the message box.
  function syncSend() {
    var empty = !inputEl.value.trim() && !pendingFiles.length;
    formEl.querySelector("#lvc-send").setAttribute("aria-disabled", String(empty));
  }

  function autogrow() {
    inputEl.style.height = "auto";
    inputEl.style.height = Math.min(inputEl.scrollHeight, 120) + "px";
  }

  // --- open / close -----------------------------------------------------------

  // prefill (optional string, from data-livechat-message or
  // Livechat.open("…")) seeds the input — but never over a visitor's draft.
  function openPanel(prefill, from) {
    mount();
    var opened = !isOpen;
    showPanel();
    if (inputEl) {
      if (typeof prefill === "string" && prefill && !inputEl.value.trim()) {
        inputEl.value = prefill;
        autogrow();
        syncSend();
      }
      inputEl.focus();
    }
    if (opened) announce("open", from ? { from: from } : {});
  }

  // Tells the page what the visitor did, for the site's own analytics. Never
  // what they wrote: whatever listens may send it on to a third party.
  function announce(action, detail) {
    detail = detail || {};
    detail.action = action;
    document.dispatchEvent(new CustomEvent("livechat", { detail: detail }));
  }

  // Inline, this runs once per page load and focuses nothing: a phone would
  // otherwise raise its keyboard over the page the moment it loads.
  function showPanel() {
    if (isOpen) return;
    isOpen = true;
    lastFocused = document.activeElement;
    if (!inline) {
      sessionSet("livechat_open", "1");
      endLauncherGreeting();
    }

    // The panel is built once and then hidden/shown — closing must never
    // throw away the rendered thread or a half-written message.
    var panel = document.getElementById("lvc-panel");
    if (!panel) {
      panel = buildPanel();
      root.appendChild(panel);
    }
    panel.hidden = false;
    if (!inline) {
      panel.setAttribute("aria-modal", isMobileModal() ? "true" : "false");
      if (isMobileModal()) lockScroll();
      bindViewport(); // pin the panel above the keyboard on phones
    }
    setUnread(0);
    poll();
    schedulePoll();
  }

  function closePanel() {
    if (inline) return; // the page is the chat; there is nothing to close
    isOpen = false;
    sessionSet("livechat_open", "");
    var panel = document.getElementById("lvc-panel");
    if (panel) panel.hidden = true;
    unbindViewport();
    unlockScroll();
    syncLauncher();
    if (lastFocused && document.contains(lastFocused)) lastFocused.focus();
    schedulePoll();
  }

  // Never inline: the page owns its own scrolling, focus and keyboard there,
  // and a scroll lock would pin a host page that merely contains the chat.
  function isMobileModal() {
    return !inline && !!(mobileModal && mobileModal.matches);
  }

  // --- expand / collapse (desktop) --------------------------------------------

  function lineIcon(shapes) {
    return svgIcon(15, { fill: "none", stroke: "currentColor", "stroke-width": "2",
                         "stroke-linecap": "round", "stroke-linejoin": "round" }, shapes);
  }

  function expandIcon() {
    return lineIcon([
      ["polyline", { points: "15 3 21 3 21 9" }], ["polyline", { points: "9 21 3 21 3 15" }],
      ["line", { x1: "21", y1: "3", x2: "14", y2: "10" }], ["line", { x1: "3", y1: "21", x2: "10", y2: "14" }]
    ]);
  }

  function collapseIcon() {
    return lineIcon([
      ["polyline", { points: "4 14 10 14 10 20" }], ["polyline", { points: "20 10 14 10 14 4" }],
      ["line", { x1: "14", y1: "10", x2: "21", y2: "3" }], ["line", { x1: "10", y1: "14", x2: "3", y2: "21" }]
    ]);
  }

  function pageIcon() {
    return lineIcon([
      ["path", { d: "M14 4h6v6" }], ["path", { d: "M20 4l-9 9" }],
      ["path", { d: "M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5" }]
    ]);
  }

  function toggleExpand() {
    if (isMobileModal()) return;
    expanded = !expanded;
    sessionSet("livechat_expanded", expanded ? "1" : "");
    applyExpanded();
  }

  // Reflect the current state onto the panel and the header button. A no-op on
  // phones — the class is never added there, so the full-screen panel stands.
  function applyExpanded() {
    var on = expanded && !inline && !isMobileModal();
    if (root) root.classList.toggle("lvc-expanded", on);
    if (!expandBtnEl) return;
    var label = on ? config.labels.collapse : config.labels.expand;
    expandBtnEl.setAttribute("aria-label", label);
    expandBtnEl.title = label;
    expandBtnEl.textContent = "";
    expandBtnEl.appendChild(on ? collapseIcon() : expandIcon());
  }

  // Tab cycles inside the panel only while it is the full-screen mobile
  // modal; the desktop popover deliberately lets focus reach the page.
  function trapFocus(event) {
    if (event.key !== "Tab" || !isMobileModal()) return;
    var panel = document.getElementById("lvc-panel");
    var focusable = panel.querySelectorAll(
      "button, [href], input:not([tabindex='-1']), textarea, select");
    if (!focusable.length) return;
    var first = focusable[0];
    var last = focusable[focusable.length - 1];
    if (event.shiftKey && document.activeElement === first) {
      event.preventDefault();
      last.focus();
    } else if (!event.shiftKey && document.activeElement === last) {
      event.preventDefault();
      first.focus();
    }
  }

  // A real iOS scroll lock. `overflow:hidden` alone is ignored by Safari for
  // touch scrolling, so the page can slide behind the full-screen panel while
  // the keyboard changes the visual viewport. Pinning <body>, hiding overflow
  // on both root elements, and cancelling touch scroll that escapes the message
  // list keeps the host page frozen while the modal remains scrollable.
  function lockScroll() {
    if (savedBodyStyle !== null) return;
    savedScrollY = window.pageYOffset || document.documentElement.scrollTop || 0;
    savedBodyStyle = document.body.getAttribute("style") || "";
    savedHtmlStyle = document.documentElement.getAttribute("style") || "";

    var html = document.documentElement.style;
    html.overflow = "hidden";
    html.overscrollBehavior = "none";

    var body = document.body.style;
    body.position = "fixed";
    body.top = -savedScrollY + "px";
    body.left = "0";
    body.right = "0";
    body.width = "100%";
    body.overflow = "hidden";
    body.overscrollBehavior = "none";

    document.addEventListener("touchstart", rememberTouchY, { passive: true });
    document.addEventListener("touchmove", preventBackgroundTouchMove, { passive: false });
  }

  function unlockScroll() {
    if (savedBodyStyle === null) return;
    document.removeEventListener("touchstart", rememberTouchY);
    document.removeEventListener("touchmove", preventBackgroundTouchMove);
    document.documentElement.setAttribute("style", savedHtmlStyle || "");
    document.body.setAttribute("style", savedBodyStyle);
    savedBodyStyle = null;
    savedHtmlStyle = null;
    window.scrollTo(0, savedScrollY);
  }

  function rememberTouchY(event) {
    if (event.touches && event.touches.length) lastTouchY = event.touches[0].clientY;
  }

  function preventBackgroundTouchMove(event) {
    if (!isOpen || !isMobileModal()) return;
    var target = event.target;
    if (target && target.closest && target.closest("#lvc-input")) return;

    var scroller = target && target.closest ? target.closest("#lvc-list") : null;
    if (!scroller) {
      event.preventDefault();
      return;
    }

    var touchY = event.touches && event.touches.length ? event.touches[0].clientY : lastTouchY;
    var movingDown = touchY > lastTouchY;
    var atTop = scroller.scrollTop <= 0;
    var atBottom = Math.ceil(scroller.scrollTop + scroller.clientHeight) >= scroller.scrollHeight;
    lastTouchY = touchY;

    if ((movingDown && atTop) || (!movingDown && atBottom)) event.preventDefault();
  }

  // --- mobile keyboard: keep the full-screen panel above the keyboard ---------

  // On phones the panel is position:fixed at height:100dvh. When the composer
  // is focused, iOS Safari draws the keyboard OVER that fixed box without
  // resizing it — the send row ends up hidden behind the keyboard and the
  // layout breaks. The visualViewport API reports the actually-visible
  // rectangle (viewport minus keyboard), so we pin the panel to it: its height
  // shrinks to the visible area and its top follows any viewport offset, which
  // sits the composer just above the keyboard. Desktop never runs this — the
  // work is gated on the mobile media query, and we clear the inline styles the
  // moment it stops matching (e.g. a phone rotated to a wide viewport).
  function syncViewport() {
    var panel = document.getElementById("lvc-panel");
    if (!panel || !window.visualViewport) return;
    if (isMobileModal()) {
      if (isOpen) lockScroll();
      panel.style.height = window.visualViewport.height + "px";
      panel.style.top = window.visualViewport.offsetTop + "px";
      scrollToBottom(); // newest message stays in view above the keyboard
    } else {
      // Not the mobile modal — hand height/top back to the stylesheet.
      unlockScroll();
      panel.style.height = "";
      panel.style.top = "";
    }
  }

  function bindViewport() {
    if (!window.visualViewport) return; // older browsers: no-op, CSS stands
    window.visualViewport.addEventListener("resize", syncViewport);
    window.visualViewport.addEventListener("scroll", syncViewport);
    syncViewport(); // apply once on open (covers a keyboard already up)
  }

  function unbindViewport() {
    if (!window.visualViewport) return;
    window.visualViewport.removeEventListener("resize", syncViewport);
    window.visualViewport.removeEventListener("scroll", syncViewport);
    var panel = document.getElementById("lvc-panel");
    if (panel) {
      panel.style.height = "";
      panel.style.top = "";
    }
  }

  // --- polling ----------------------------------------------------------------

  // A guest who never wrote has no thread. guestThread is set only by embed.js,
  // which is never cached; anything else leaves it unknown, and unknown asks.
  function mayHaveThread() {
    return isOpen || hasThread || config.authenticated || config.guestThread !== false;
  }

  function threadIsKnown() {
    return threadKnown || config.guestThread === false;
  }

  function schedulePoll() {
    if (pollTimer) clearTimeout(pollTimer);
    if (document.hidden) return;
    // A guest who never wrote has no thread: nothing to poll for.
    if (!isOpen && !hasThread && !config.authenticated) return;

    pollTimer = setTimeout(function () {
      poll();
      schedulePoll();
    }, isOpen ? OPEN_POLL_MS : CLOSED_POLL_MS);
  }

  function poll() {
    if (fetching) {
      pollAgain = true;
      return;
    }
    fetching = true;
    pollAgain = false;

    request("GET", "/conversation?after=" + lastRenderedId)
      .then(function (response) { return response.ok ? response.json() : null; })
      .then(function (data) {
        fetching = false;
        if (!data) return;

        hasThread = data.status !== null;
        hasEmail = !!data.email;
        threadKnown = true;
        if (data.cable) ensureCable(data.cable);

        if (isOpen) {
          // Only an open panel renders (and thereby "consumes") messages;
          // while closed, the poll feeds the badge and nothing else.
          var messages = appendNew(data.messages || []);
          seenThrough = data.seen_through || null;
          syncSeen();
          setTyping(!!data.typing && !messages.some(function (message) { return message.author === "agent"; }));
          if (data.unread > 0) request("POST", "/read");
          setUnread(0);
          syncEmailRow();
          syncGuestEmail();
          if (emailToConfirm && messages.length) confirmEmail();
        } else {
          setUnread(data.unread || 0);
          syncLauncherGreeting();
        }
      })
      .catch(function () { fetching = false; })
      .then(function () { if (pollAgain) poll(); });
  }

  var unreadCount = 0;

  function setUnread(count) {
    unreadCount = count;
    if (badgeEl) {
      badgeEl.hidden = !(count > 0);
      badgeEl.textContent = count > 9 ? "9+" : String(count);
    }
    syncLauncher();
    syncOpenerBadges();
  }

  // Hosts that hide the launcher still get an unread indicator: every
  // data-livechat-open element carries a small count badge while replies
  // are waiting, and loses it the moment the panel opens.
  function syncOpenerBadges() {
    var openers = document.querySelectorAll("[data-livechat-open]");
    for (var i = 0; i < openers.length; i++) {
      var badge = openers[i].querySelector(".lvc-opener-badge");
      if (unreadCount > 0) {
        if (!badge) {
          badge = document.createElement("span");
          var hostClass = openers[i].getAttribute("data-livechat-badge-class");
          badge.className = "lvc-opener-badge" + (hostClass ? " " + hostClass : "");
          openers[i].appendChild(badge);
        }
        badge.textContent = unreadCount > 9 ? "9+" : String(unreadCount);
      } else if (badge) {
        badge.remove();
      }
    }
  }

  function syncEmailRow() {
    if (!emailRowEl) return;
    emailRowEl.hidden = !(hasThread && !hasEmail && !config.authenticated);
  }

  // --- messages ---------------------------------------------------------------

  // Adds the messages not shown yet, and returns them. They are never compared
  // by id: where the host uses uuids, ids say nothing about order.
  function appendNew(messages) {
    if (!listEl) return [];
    var added = messages.filter(function (message) { return !shownIds[message.id]; });
    added.forEach(function (message) { shownIds[message.id] = true; });
    if (added.length) lastRenderedId = added[added.length - 1].id;
    added.forEach(appendMessage);
    return added;
  }

  function appendMessage(message) {
    if (message.author === "system") {
      var line = document.createElement("div");
      line.className = "lvc-system";
      var text = message.event === "resolved"
        ? config.labels.eventResolved
        : config.labels.eventReopened;
      line.textContent = text + " · " + formatMessageTime(message.at);
      listEl.appendChild(line);
      lastAuthorKey = null;
      lastAuthor = "system";
      syncSeen();
      keepTypingLast();
      scrollToBottom();
      return;
    }

    // The author header appears only when the sender changes — a run of
    // messages from the same person reads as one block.
    var authorKey = message.author + ":" + (message.label || "");
    if (authorKey !== lastAuthorKey) {
      var who = document.createElement("div");
      who.className = "lvc-who lvc-who-" + message.author;
      var name = message.author === "visitor"
        ? config.labels.you
        : (message.label || config.labels.team);
      who.textContent = name + " · " + formatMessageTime(message.at);
      listEl.appendChild(who);
      lastAuthorKey = authorKey;
    }

    var bubble = document.createElement("div");
    bubble.className = "lvc-msg lvc-" + message.author;
    if (message.body) linkify(bubble, message.body);
    renderAttachments(bubble, message.attachments);
    bubble.title = localTime(new Date(message.at));
    listEl.appendChild(bubble);
    lastAuthor = message.author;
    syncSeen();
    keepTypingLast();
    scrollToBottom();
  }

  // "Seen" under the visitor's newest message, once an agent has read it.
  // Only while it is the newest message: a reply below says more.
  function syncSeen() {
    if (!listEl) return;
    var show = lastAuthor === "visitor" && lastRenderedId === seenThrough;
    if (!show) {
      if (seenEl) seenEl.hidden = true;
      return;
    }
    if (!seenEl) {
      seenEl = document.createElement("div");
      seenEl.className = "lvc-seen";
      seenEl.textContent = config.labels.seen;
    }
    seenEl.hidden = false;
    var anchor = typingEl && typingEl.parentNode === listEl ? typingEl : null;
    if (seenEl.parentNode !== listEl || seenEl.nextSibling !== anchor) listEl.insertBefore(seenEl, anchor);
  }

  // Text, with web addresses and emails as links. Built from text nodes and
  // anchors only, never HTML, and only http(s) and mailto hrefs come out.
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
      var link = document.createElement("a");
      link.className = "lvc-link";
      link.href = href;
      link.textContent = found;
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

  function setTyping(show) {
    if (!typingEl) return;
    typingEl.hidden = !show;
    keepTypingLast();
    if (show) scrollToBottom();
  }

  function keepTypingLast() {
    if (typingEl && listEl && listEl.lastChild !== typingEl) listEl.appendChild(typingEl);
  }

  // Images show inline (a thumbnail linking to the full file); everything
  // else is a labelled download link. Both hit the engine's gated route.
  function renderAttachments(bubble, attachments) {
    if (!attachments || !attachments.length) return;
    var wrap = document.createElement("div");
    wrap.className = "lvc-atts";
    attachments.forEach(function (att) {
      var link = document.createElement("a");
      link.href = att.url;
      link.target = "_blank";
      link.rel = "noopener";
      if (att.image) {
        link.className = "lvc-att-img";
        var img = document.createElement("img");
        img.src = att.url;
        img.alt = att.name;
        img.loading = "lazy";
        // The image loads after its bubble is placed and grows the panel —
        // re-pin to the bottom so a just-arrived image stays in view.
        img.addEventListener("load", scrollToBottom);
        link.appendChild(img);
      } else if (att.audio) {
        var audio = document.createElement("audio");
        audio.className = "lvc-att-audio";
        audio.controls = true;
        audio.preload = "metadata";
        audio.src = att.url;
        audio.setAttribute("aria-label", att.name);
        wrap.appendChild(audio);
        return;
      } else {
        link.className = "lvc-att-file";
        link.textContent = att.name;
      }
      wrap.appendChild(link);
    });
    bubble.appendChild(wrap);
  }

  function scrollToBottom() {
    if (listEl) listEl.scrollTop = listEl.scrollHeight;
  }

  function formatMessageTime(value) {
    if (!value) return "";
    var date = new Date(value);
    if (isNaN(date.getTime())) return "";
    return localTime(date, {
      day: "numeric", month: "short", hour: "2-digit", minute: "2-digit"
    });
  }

  // In the chat's language, not the browser's. Where the two are the same
  // language the browser's own region decides: 14:00 in en-GB, 2:00 PM in en-US.
  function localTime(date, options) {
    var language = function (tag) { return String(tag).toLowerCase().split(/[-_]/)[0]; };
    var region = (navigator.languages || []).filter(function (tag) {
      return language(tag) === language(config.locale);
    })[0];
    try {
      return date.toLocaleString(region || config.locale.replace("_", "-"), options);
    } catch (e) {
      return date.toLocaleString(undefined, options); // an app's own locale name, like "pirate_en"
    }
  }

  function noteTyping() {
    if (!hasThread || !inputEl || !inputEl.value.trim()) return;
    var now = Date.now();
    if (now - lastTypingSentAt < 3000) return;
    lastTypingSentAt = now;
    request("POST", "/typing").catch(function () { /* typing hints are best-effort */ });
  }

  // --- realtime (optional) ----------------------------------------------------

  // A tiny Action Cable client over the native WebSocket protocol — no
  // @rails/actioncable dependency, no build step. Opens once per conversation
  // stream; a data message is a nudge, so we just poll() through the normal
  // gated path. Polling keeps running regardless, so this only ever makes the
  // widget faster, never load-bearing.
  function ensureCable(info) {
    if (cableDisabled || !info.stream || !window.WebSocket) return;
    if (cableStream === info.stream && cableSocket) return; // already connected

    cableStream = info.stream;
    var identifier = JSON.stringify({
      channel: "Livechat::StreamChannel", signed_stream: info.stream
    });
    try {
      if (cableSocket) cableSocket.close();
      var proto = window.location.protocol === "https:" ? "wss://" : "ws://";
      cableSocket = new WebSocket(proto + window.location.host + info.url, ["actioncable-v1-json"]);
    } catch (e) {
      cableSocket = null;
      return;
    }

    cableSocket.onmessage = function (event) {
      var data;
      try { data = JSON.parse(event.data); } catch (e) { return; }
      if (data.type === "welcome") {
        cableSocket.send(JSON.stringify({ command: "subscribe", identifier: identifier }));
      } else if (data.type === "reject_subscription") {
        cableDisabled = true; // never retry; polling carries on
        if (cableSocket) cableSocket.close();
      } else if (data.message) {
        poll();
      }
    };
    cableSocket.onclose = function () {
      cableSocket = null;
      // Allow a reconnect on the next poll unless the server rejected us.
      if (!cableDisabled) cableStream = null;
    };
  }

  function send() {
    var body = (inputEl.value || "").trim();
    if (mediaRecorder || sending) return;
    if (!body && !pendingFiles.length) return inputEl.focus();
    var email = asksEmail ? guestEmailEl.value.trim() : "";
    if (asksEmail && !/^\S+@\S+\.[^\s.]+$/.test(email)) return askForEmail();
    sending = true;
    errorEl.hidden = true;
    var button = formEl.querySelector("button[type=submit]");
    button.disabled = true;

    request("POST", "/messages", buildMessagePayload(body, email))
      .then(function (response) {
        return response.json().then(function (data) {
          return { ok: response.ok, data: data };
        });
      })
      .then(function (result) {
        sending = false;
        button.disabled = false;
        if (result.ok && result.data.message.id === null) {
          // The server took it for a bot's and stored nothing. If a person's
          // browser filled the trap, their next press goes through.
          honeypotEl.firstChild.value = "";
          showError(config.labels.errorSend);
        } else if (result.ok) {
          inputEl.value = "";
          hasThread = true;
          if (email) {
            hasEmail = true;
            emailToConfirm = email;
          }
          syncGuestEmail();
          autogrow();
          lastTypingSentAt = 0;
          clearFiles();
          // Fetch everything after the last message shown, not just this one:
          // a reply that landed since the last poll has a lower id, and
          // appending this message first would skip it for good.
          poll();
          syncEmailRow();
          inputEl.focus();
          announce("message", { first: result.data.first });
        } else if (result.data.email_required && guestEmailEl) {
          emailDemanded = true;
          hasThread = false;
          syncGuestEmail();
          askForEmail();
        } else {
          showError((result.data.errors || [])[0] || config.labels.errorSend);
        }
      })
      .catch(function () {
        sending = false;
        button.disabled = false;
        showError(config.labels.errorSend);
      });
  }

  // Multipart only when there are files to carry — otherwise a plain JSON
  // object, so text-only sends stay exactly as they were.
  //
  // The chat page sends no page_url: "where they got stuck" would otherwise
  // read "the chat page" for every message written there.
  function buildMessagePayload(body, email) {
    var pageUrl = inline ? null : window.location.href;
    var trap = honeypotEl.firstChild.value;
    if (!pendingFiles.length) {
      var payload = { body: body, page_url: pageUrl, locale: config.locale };
      if (email) payload.email = email;
      if (trap) payload.website = trap;
      return payload;
    }
    var form = new FormData();
    if (trap) form.append("website", trap);
    form.append("body", body);
    if (email) form.append("email", email);
    if (pageUrl) form.append("page_url", pageUrl);
    form.append("locale", config.locale);
    pendingFiles.forEach(function (file) { form.append("files[]", file, file.name || "voice-message.webm"); });
    return form;
  }

  function showError(text) {
    errorEl.textContent = text;
    errorEl.hidden = false;
    scrollToBottom(); // the line takes its height from the list
  }

  // --- transport --------------------------------------------------------------

  function request(method, path, body) {
    var options = {
      method: method,
      headers: { "Accept": "application/json" },
      credentials: "same-origin"
    };
    if (method !== "GET") {
      var token = document.querySelector('meta[name="csrf-token"]');
      if (token) options.headers["X-CSRF-Token"] = token.content;
      if (body instanceof FormData) {
        // Let the browser set multipart Content-Type with its boundary.
        options.body = body;
      } else {
        options.headers["Content-Type"] = "application/json";
        options.body = JSON.stringify(body || {});
      }
    }
    return fetch(config.endpoint + path, options);
  }

  // --- session state (survives Turbo visits; try/catch for private modes) ------

  function sessionGet(key) {
    try { return window.sessionStorage.getItem(key); } catch (e) { return null; }
  }

  function sessionSet(key, value) {
    try {
      if (value) window.sessionStorage.setItem(key, value);
      else window.sessionStorage.removeItem(key);
    } catch (e) { /* storage unavailable — open state just won't persist */ }
  }

  // --- styles -------------------------------------------------------------------

  function injectStyles() {
    var css =
      "#lvc-root{color-scheme:light;--lvc-accent:#2563eb;--lvc-accent-text:#fff;--lvc-surface:#fff;" +
      "--lvc-text:#1c2024;--lvc-muted:#5f6673;--lvc-border:#e5e7eb;--lvc-bg:#f6f7f9;" +
      "font:14px/1.45 system-ui,-apple-system,'Segoe UI',sans-serif;color:var(--lvc-text)}" +
      // :where() keeps the weight of the rule above, so a host's own tokens
      // that beat one beat both.
      "#lvc-root:where(.lvc-dark){color-scheme:dark;--lvc-surface:#1a1f26;--lvc-text:#e6e8ea;" +
      "--lvc-muted:#9aa2ab;--lvc-border:#2a313a;--lvc-bg:#111418}" +
      "#lvc-root *{box-sizing:border-box;margin:0;padding:0}" +
      // Tailwind's preflight (and similar resets) give svg max-width:100% and
      // height:auto. Inside a button sized by its content that percentage has
      // nothing to resolve against and collapses the icon to 0x0.
      "#lvc-root svg,#lvc-launcher svg{max-width:none;flex-shrink:0}" +
      "#lvc-launcher{position:fixed;bottom:20px;right:20px;z-index:" + Z + ";width:54px;height:54px;" +
      "border-radius:50%;border:none;background:var(--lvc-accent);color:var(--lvc-accent-text);" +
      "cursor:pointer;box-shadow:0 4px 14px rgba(0,0,0,.25);display:flex;align-items:center;" +
      "justify-content:center}" +
      "#lvc-launcher:hover{filter:brightness(1.08)}" +
      "#lvc-root .lvc-icon-close,#lvc-root.lvc-open .lvc-icon-chat{display:none}" +
      "#lvc-root.lvc-open .lvc-icon-close{display:block}" +
      "#lvc-root[dir=rtl] #lvc-launcher{right:auto;left:20px}" +
      "#lvc-launcher-greeting{position:fixed;bottom:86px;right:20px;z-index:" + Z + ";width:310px;display:flex;" +
      "align-items:flex-start;background:var(--lvc-surface);border:1px solid var(--lvc-border);" +
      "border-radius:16px 16px 4px 16px;box-shadow:0 10px 30px rgba(0,0,0,.18)}" +
      "#lvc-root[dir=rtl] #lvc-launcher-greeting{right:auto;left:20px;border-radius:16px 16px 16px 4px}" +
      "#lvc-root #lvc-launcher-greeting button{border:none;background:none;font:inherit;cursor:pointer}" +
      "#lvc-root #lvc-launcher-greeting .lvc-greeting-open{flex:1;min-width:0;display:flex;align-items:flex-start;" +
      "gap:12px;padding:14px;padding-inline-end:0;color:var(--lvc-text);text-align:start;overflow-wrap:anywhere}" +
      // A logo drawn for the header's brand color would vanish on a light card.
      "#lvc-root #lvc-launcher-greeting img{width:40px;height:40px;flex:0 0 40px;border-radius:50%;" +
      "object-fit:cover;background:var(--lvc-accent)}" +
      "#lvc-root .lvc-greeting-who{display:block;margin-bottom:2px;font-size:12px;color:var(--lvc-muted)}" +
      "#lvc-root .lvc-greeting-text{display:block}" +
      "#lvc-root #lvc-launcher-greeting .lvc-greeting-close{flex:0 0 32px;height:32px;margin:2px;font-size:20px;" +
      "line-height:1;color:var(--lvc-muted);border-radius:8px}" +
      "#lvc-root #lvc-launcher-greeting .lvc-greeting-close:hover{background:var(--lvc-bg);color:var(--lvc-text)}" +
      // Computers only: on a phone or a tablet it would cover what they came to read.
      "@media(max-width:767px),(hover:none) and (pointer:coarse){#lvc-root #lvc-launcher-greeting{display:none}}" +
      "#lvc-badge{position:absolute;top:-4px;right:-4px;min-width:20px;height:20px;padding:0 5px;" +
      "border-radius:999px;background:#dc2626;color:#fff;font-size:12px;font-weight:700;" +
      "line-height:20px;text-align:center}" +
      "#lvc-panel{position:fixed;bottom:86px;right:20px;z-index:" + Z + ";width:360px;max-width:calc(100vw - 24px);" +
      "height:520px;max-height:calc(100dvh - 110px);background:var(--lvc-surface);border:1px solid var(--lvc-border);" +
      "border-radius:14px;box-shadow:0 12px 40px rgba(0,0,0,.28);display:flex;flex-direction:column;overflow:hidden}" +
      "#lvc-panel[hidden]{display:none}" +
      "#lvc-root[dir=rtl] #lvc-panel{right:auto;left:20px}" +
      "#lvc-root.lvc-no-launcher #lvc-panel{bottom:20px;max-height:calc(100dvh - 40px)}" +
      // position/z-index keep the header above the scrolling list, and
      // flex-shrink:0 stops it collapsing — together they stop a message
      // bubble from bleeding over the header's rounded bottom edge.
      "#lvc-header{position:relative;z-index:2;flex-shrink:0;display:flex;align-items:flex-start;" +
      "justify-content:space-between;gap:8px;padding:14px 16px;background:var(--lvc-accent);" +
      "color:var(--lvc-accent-text)}" +
      "#lvc-identity{display:flex;align-items:center;gap:10px;min-width:0}" +
      "#lvc-avatar{width:44px;height:44px;flex:0 0 44px;border-radius:50%;object-fit:cover}" +
      "#lvc-titles{min-width:0}" +
      "#lvc-header strong{display:block;font-size:15px}" +
      "#lvc-header span{display:block;font-size:12px;margin-top:2px}" +
      "#lvc-actions{display:flex;align-items:center;gap:2px}" +
      "#lvc-close{border:none;background:none;color:var(--lvc-accent-text);font-size:22px;" +
      "line-height:1;cursor:pointer;padding:2px 6px;border-radius:6px}" +
      "#lvc-close:hover{background:rgba(255,255,255,.15)}" +
      "#lvc-root #lvc-expand{border:none;background:none;color:var(--lvc-accent-text);cursor:pointer;" +
      "padding:5px 6px;border-radius:6px;display:flex;align-items:center;justify-content:center;opacity:.9}" +
      "#lvc-root #lvc-expand:hover{background:rgba(255,255,255,.15);opacity:1}" +
      "#lvc-root #lvc-open-page{color:var(--lvc-accent-text);padding:5px 6px;border-radius:6px;" +
      "display:flex;align-items:center;justify-content:center;opacity:.9}" +
      "#lvc-root #lvc-open-page:hover{background:rgba(255,255,255,.15);opacity:1}" +
      // Desktop only: a roomier panel for long threads and image-heavy chats.
      // Guarded by min-width so it can never shrink the full-screen mobile panel.
      "@media(min-width:481px){#lvc-root.lvc-expanded #lvc-panel{top:20px;bottom:20px;" +
      "width:min(520px,calc(100vw - 40px));height:auto;max-height:none}}" +
      // min-height:0 lets this flex child actually scroll within the panel
      // instead of overflowing it (the classic flexbox scroll gotcha).
      "#lvc-list{flex:1;min-height:0;overflow-y:auto;overscroll-behavior:contain;padding:14px;" +
      "background:var(--lvc-surface);display:flex;flex-direction:column;gap:4px}" +
      // Class rules carry the #lvc-root prefix so they outrank the
      // id-level `#lvc-root *` reset above.
      "#lvc-root .lvc-who{font-size:11px;color:var(--lvc-muted);margin:8px 4px 2px}" +
      "#lvc-root .lvc-who-visitor{text-align:right}" +
      "#lvc-root[dir=rtl] .lvc-who-visitor{text-align:left}" +
      "#lvc-root .lvc-msg{max-width:82%;padding:8px 12px;border-radius:14px;white-space:pre-wrap;" +
      "overflow-wrap:anywhere;font-size:14px}" +
      "#lvc-root .lvc-visitor{align-self:flex-end;background:var(--lvc-accent);color:var(--lvc-accent-text);" +
      "border-bottom-right-radius:4px}" +
      "#lvc-root[dir=rtl] .lvc-visitor{align-self:flex-start;border-bottom-right-radius:14px;" +
      "border-bottom-left-radius:4px}" +
      "#lvc-root .lvc-agent{align-self:flex-start;background:var(--lvc-bg);border:1px solid var(--lvc-border);" +
      "border-bottom-left-radius:4px}" +
      "#lvc-root[dir=rtl] .lvc-agent{align-self:flex-end;border-bottom-left-radius:14px;" +
      "border-bottom-right-radius:4px}" +
      "#lvc-root .lvc-msg a.lvc-link{color:inherit;text-decoration:underline;overflow-wrap:anywhere}" +
      "#lvc-root .lvc-seen{align-self:flex-end;color:var(--lvc-muted);font-size:11px;margin:-2px 2px 4px}" +
      "#lvc-root[dir=rtl] .lvc-seen{align-self:flex-start}" +
      "#lvc-root .lvc-system{align-self:center;color:var(--lvc-muted);font-size:12px;margin:8px 0}" +
      "#lvc-root .lvc-typing{align-self:flex-start;color:var(--lvc-muted);font-size:12px;" +
      "margin:6px 4px 2px;font-style:italic}" +
      "#lvc-error{padding:6px 14px;color:#dc2626;font-size:13px}" +
      "#lvc-root.lvc-dark #lvc-error{color:#f87171}" +
      "#lvc-email{padding:8px 14px;border-top:1px solid var(--lvc-border);font-size:12px;" +
      "color:var(--lvc-muted)}" +
      "#lvc-email div{display:flex;gap:6px;margin-top:6px}" +
      "#lvc-email input{flex:1;padding:6px 8px;border:1px solid var(--lvc-border);border-radius:8px;" +
      "background:var(--lvc-bg);color:var(--lvc-text);font:inherit}" +
      "#lvc-email button{padding:6px 10px;border:1px solid var(--lvc-border);border-radius:8px;" +
      "background:var(--lvc-surface);color:var(--lvc-text);font:inherit;cursor:pointer}" +
      // The composer is one bordered box (Intercom-style): textarea on top, a
      // toolbar row below. focus-within lights the whole box, so it reads as a
      // single control.
      "#lvc-form{display:flex;flex-direction:column;gap:6px;margin:10px 12px;padding:8px 10px;" +
      "border:1px solid var(--lvc-border);border-radius:16px;background:var(--lvc-bg)}" +
      // A single, quiet accent border on focus — no extra ring.
      "#lvc-form:focus-within{border-color:var(--lvc-accent)}" +
      // appearance:none flattens Safari's default textarea bevel, which would
      // otherwise show as a second inset box inside the composer.
      "#lvc-root #lvc-input{-webkit-appearance:none!important;appearance:none!important;border:none!important;" +
      "box-shadow:none!important;background:transparent!important;resize:none;font:inherit;color:var(--lvc-text);" +
      "padding:4px 4px 0;max-height:120px;outline:none!important}" +
      "#lvc-toolbar{display:flex;align-items:center;justify-content:space-between;gap:8px}" +
      "#lvc-tools{display:flex;align-items:center;gap:2px}" +
      // Tool buttons (attach, and room for more) are quiet — the accent is the
      // send button's alone.
      "#lvc-root .lvc-tool{border:none;background:none;color:var(--lvc-muted);width:32px;height:32px;" +
      "display:flex;align-items:center;justify-content:center;cursor:pointer;border-radius:8px;padding:0}" +
      "#lvc-root .lvc-tool:hover{background:var(--lvc-border);color:var(--lvc-text)}" +
      "#lvc-root #lvc-record.lvc-recording-on{color:#dc2626}" +
      "#lvc-root #lvc-form.lvc-is-recording #lvc-attach,#lvc-root #lvc-form.lvc-is-recording #lvc-record" +
      "{display:none}" +
      "#lvc-send{border:none;border-radius:50%;background:var(--lvc-accent);color:var(--lvc-accent-text);" +
      "width:32px;height:32px;min-width:32px;display:flex;align-items:center;justify-content:center;" +
      "cursor:pointer;padding:0}" +
      "#lvc-send:disabled,#lvc-root button[aria-disabled=true]{opacity:.4;cursor:default}" +
      "#lvc-send span{display:none}" +
      // The first message of a guest who must leave an email. The field shares
      // the send button's row, or gets its own where there are tool buttons.
      "#lvc-guest-email{display:none}" +
      "#lvc-form.lvc-asks-email #lvc-toolbar{flex-wrap:wrap;align-items:flex-end;margin-top:4px;padding-top:8px;" +
      "border-top:1px solid var(--lvc-border)}" +
      "#lvc-form.lvc-asks-email #lvc-tools:empty{display:none}" +
      "#lvc-form.lvc-asks-email #lvc-guest-email{display:block;flex:1 1 100%;order:-1;min-width:0}" +
      "#lvc-form.lvc-asks-email #lvc-tools:empty~#lvc-guest-email{flex-basis:0}" +
      "#lvc-guest-email label{display:block;margin:0 2px 4px;font-size:12px;color:var(--lvc-muted)}" +
      "#lvc-root #lvc-guest-email input{box-sizing:border-box;width:100%;height:34px;margin:0;padding:0 10px;" +
      "border:1px solid var(--lvc-border);border-radius:10px;background:var(--lvc-surface);" +
      "color:var(--lvc-text);font:inherit;outline:none;box-shadow:none}" +
      "#lvc-root #lvc-guest-email input:focus{border-color:var(--lvc-accent)}" +
      "#lvc-root #lvc-guest-email input[aria-invalid]{border-color:#dc2626}" +
      "#lvc-form.lvc-asks-email #lvc-send{width:auto;height:34px;padding:0 14px;gap:6px;border-radius:10px;" +
      "font:inherit;font-weight:600}" +
      "#lvc-form.lvc-asks-email #lvc-send span{display:inline}" +
      "#lvc-root[dir=rtl] #lvc-send svg{transform:scaleX(-1)}" +
      // Pending-file chips ride at the top of the composer box.
      "#lvc-files{display:flex;flex-wrap:wrap;gap:6px;padding:2px 2px 0}" +
      "#lvc-files[hidden]{display:none}" +
      "#lvc-root .lvc-chip{display:inline-flex;align-items:center;gap:6px;max-width:100%;" +
      "padding:4px 6px 4px 10px;border:1px solid var(--lvc-border);border-radius:999px;" +
      "background:var(--lvc-bg);font-size:12px}" +
      "#lvc-root .lvc-chip-name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:180px}" +
      "#lvc-root .lvc-chip-x{border:none;background:none;color:var(--lvc-muted);font-size:16px;" +
      "line-height:1;cursor:pointer;padding:0 2px}" +
      "#lvc-root .lvc-chip-x:hover{color:var(--lvc-text)}" +
      "#lvc-recording{display:inline-flex;align-items:center;gap:8px;height:32px;padding:0 4px 0 8px;" +
      "border:1px solid var(--lvc-border);border-radius:999px;background:var(--lvc-surface);" +
      "color:var(--lvc-muted);font-size:12px;white-space:nowrap}" +
      "#lvc-recording[hidden]{display:none}" +
      "#lvc-root .lvc-recording-status{display:inline-grid;grid-template-columns:8px 24px 34px;" +
      "align-items:center;gap:6px;font-variant-numeric:tabular-nums}" +
      "#lvc-root .lvc-recording-dot{width:8px;height:8px;border-radius:50%;background:#dc2626;" +
      "box-shadow:0 0 0 3px rgba(220,38,38,.12)}" +
      "#lvc-root .lvc-recording-rec{font-size:10px;font-weight:700;letter-spacing:.04em;color:#dc2626}" +
      "#lvc-root .lvc-recording-actions{display:flex;align-items:center;gap:4px}" +
      "#lvc-root .lvc-recording-actions button{width:24px;height:24px;border:none;border-radius:50%;" +
      "background:none;color:var(--lvc-muted);display:flex;align-items:center;justify-content:center;" +
      "padding:0;cursor:pointer}" +
      "#lvc-root .lvc-recording-actions button:hover{background:var(--lvc-border);color:var(--lvc-text)}" +
      "#lvc-root .lvc-recording-stop{background:#dc2626;color:#fff}" +
      "#lvc-root .lvc-recording-stop:hover{background:#b91c1c;color:#fff}" +
      // Attachments inside a message bubble: thumbnails and file links.
      "#lvc-root .lvc-atts{display:flex;flex-direction:column;gap:6px;margin-top:6px}" +
      "#lvc-root .lvc-att-img{display:block}" +
      "#lvc-root .lvc-att-img img{max-width:100%;max-height:220px;border-radius:8px;display:block}" +
      "#lvc-root .lvc-att-audio{display:block;width:240px;max-width:100%;height:36px}" +
      "#lvc-root .lvc-att-file{display:inline-block;padding:6px 10px;border-radius:8px;" +
      "background:rgba(0,0,0,.06);color:inherit;text-decoration:none;font-size:13px;" +
      "overflow-wrap:anywhere}" +
      "#lvc-root .lvc-att-file:hover{text-decoration:underline}" +
      "#lvc-root .lvc-visitor .lvc-att-file{background:rgba(255,255,255,.2)}" +
      // Phones get the whole screen — a chat is an app screen, not a popup.
      // Selectors repeat the id twice so they outrank the rtl/no-launcher
      // desktop rules regardless of source order.
      "@media(max-width:480px){" +
      "#lvc-root #lvc-panel,#lvc-root[dir=rtl] #lvc-panel,#lvc-root.lvc-no-launcher #lvc-panel" +
      "{left:0;right:0;top:0;bottom:0;width:100%;max-width:100%;height:100dvh;max-height:100dvh;" +
      "border-radius:0;border:none}" +
      // The panel is already full-screen here, so there's nothing to expand.
      // Two ids to outrank the base `#lvc-root #lvc-expand{display:flex}` rule —
      // a bare `#lvc-expand` loses on specificity and never hides.
      "#lvc-root #lvc-expand{display:none}" +
      // 16px stops iOS Safari from zoom-jumping into focused fields.
      "#lvc-root #lvc-input,#lvc-root #lvc-email input,#lvc-root #lvc-guest-email input{font-size:16px}" +
      // Keep the composer box above the iPhone home indicator.
      "#lvc-root #lvc-form{margin-bottom:calc(10px + env(safe-area-inset-bottom))}" +
      "}" +
      // Inline (livechat_chat, the chat page): the panel fills its element
      // instead of floating. After the phone block on purpose — equal
      // specificity, so source order makes these win there too, including the
      // card's rounded border: inside a host page it is a card at any width,
      // not the phone popover's edge-to-edge screen. (The engine's own chat
      // page, which does fill the phone, squares itself off.) min-height stops
      // an element with no height of its own from collapsing the chat to its
      // header.
      "#lvc-root.lvc-inline{height:100%}" +
      "#lvc-root.lvc-inline #lvc-panel{position:relative;top:auto;right:auto;bottom:auto;left:auto;" +
      "z-index:auto;width:100%;max-width:none;height:100%;min-height:420px;max-height:none;box-shadow:none;" +
      "border:1px solid var(--lvc-border);border-radius:14px}" +
      // Lives in host DOM (on data-livechat-open elements), so no #lvc-root prefix.
      // A host that names its own badge classes gets none of this: unlayered
      // rules would beat its layered utility classes whatever their specificity.
      // :where() keeps the old single-class weight for hosts that override it.
      ":where([data-livechat-open]:not([data-livechat-badge-class]))>.lvc-opener-badge{display:inline-flex;min-width:18px;height:18px;padding:0 5px;" +
      "margin-inline-start:6px;border-radius:999px;background:#dc2626;color:#fff;" +
      "font-size:11px;font-weight:700;line-height:18px;align-items:center;" +
      "justify-content:center;vertical-align:middle}";

    // Re-inject only when the stylesheet content actually changed. Turbo keeps
    // <head> across visits, so a tab that transitions from an old widget build
    // to a new one (a shipped update) would otherwise keep the stale <style>
    // and pin old CSS even while fresh widget.js runs. Comparing content makes
    // the styles as self-freshening as the fingerprinted script URL.
    var existing = document.getElementById("lvc-styles");
    if (existing && existing.textContent === css) return;
    if (existing) existing.remove();

    var style = document.createElement("style");
    style.id = "lvc-styles";
    style.textContent = css;
    document.head.appendChild(style);
  }
})();
