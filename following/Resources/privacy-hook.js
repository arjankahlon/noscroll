/*
 * Following: reads the data Instagram's own page downloads. Runs at document start, before
 * Instagram's code, in every tab. It sends nothing anywhere and asks for nothing extra by itself.
 *
 * 1. Privacy: any object with a "username" and an "is_private" true/false is recorded in
 *    window.__flPrivacy and kept in localStorage ("following.privacy").
 * 2. Feed pages (for the Friends feed in extras.js): every page of the Following feed and of the
 *    ranked feed this page receives is kept in window.__flFeed.pages.following / .home, keyed by
 *    the cursor it was asked for with ('' for the first page).
 * 4. Like requests: the id and headers of Instagram's own like and unlike requests are kept in
 *    localStorage ("following.likeTpl.like" / ".unlike") for the Friends feed's heart.
 * 5. Stories: the story row's list (window.__flTray), for the "seen / total" count above it.
 * 3. How to ask for the next page: the request Instagram makes for it (address, form fields,
 *    headers) is kept in window.__flFeed.template and in localStorage ("following.feedTemplate"),
 *    and the session fields of Instagram's latest request in window.__flFeed.common, so the
 *    Friends feed can repeat it with another cursor.
 */
(function () {
  if (window.__flPrivacyHook) return;
  // Debugging only: localStorage "following.plain" = "2" turns this off for testing.
  try { if (localStorage.getItem('following.plain') === '2') return; } catch (e) {}
  window.__flPrivacyHook = true;

  /* ---------- 0. No flash of Instagram's feed ---------- */
  // On the Home feed, signed in, keep the page blank until extras.js has swapped in the app's
  // own feed (it removes "fl-early"; a timer is the fallback).
  if (location.pathname === '/' && location.search.indexOf('variant=following') !== -1 &&
      /(?:^|; )ds_user_id=/.test(document.cookie)) {
    var root = document.documentElement;
    root.classList.add('fl-early');
    var st = document.createElement('style');
    st.textContent = 'html.fl-early body{opacity:0 !important}';
    (document.head || root).appendChild(st);
    setTimeout(function () { root.classList.remove('fl-early'); }, 4000);
  }

  /* ---------- 1. Privacy ---------- */
  var KEY = 'following.privacy';
  var map = {};
  try { map = JSON.parse(localStorage.getItem(KEY) || '{}') || {}; } catch (e) { map = {}; }
  window.__flPrivacy = map;

  var dirty = false;
  function save() {
    if (!dirty) return;
    dirty = false;
    try { localStorage.setItem(KEY, JSON.stringify(map)); } catch (e) {}
  }
  setInterval(save, 3000);
  addEventListener('pagehide', save);

  /* ---------- 2. Feed pages ---------- */
  // pages.following: the Following feed (newest first). pages.home: the ranked feed (Instagram's
  // suggested order), which only the Friends feed asks for.
  var feed = window.__flFeed = { pages: { following: {}, home: {} }, template: null, common: null, version: 0 };
  try { feed.template = JSON.parse(localStorage.getItem('following.feedTemplate') || 'null'); } catch (e) {}

  function walk(node, depth, ctx) {
    if (!node || typeof node !== 'object' || depth > 60) return;
    if (Array.isArray(node)) {
      for (var i = 0; i < node.length; i++) walk(node[i], depth + 1, ctx);
      return;
    }
    if (typeof node.username === 'string' && typeof node.is_private === 'boolean') {
      var u = node.username.toLowerCase();
      if (map[u] !== node.is_private) { map[u] = node.is_private; dirty = true; }
    }
    // Account ids by username (for Mute / Unmute in a profile's menu).
    if (typeof node.username === 'string') {
      var uid = String(node.pk || node.id || '');
      if (/^\d+$/.test(uid)) (window.__flUserIds = window.__flUserIds || {})[node.username.toLowerCase()] = uid;
    }
    // The story row's list (Instagram's order, with what you've seen), for the stories count.
    var tray = node.xdt_api__v1__feed__reels_tray;
    if (tray && Array.isArray(tray.tray)) { window.__flTray = tray.tray; window.__flTrayVersion = (window.__flTrayVersion || 0) + 1; }
    var conn = node.xdt_api__v1__feed__timeline__connection;
    if (conn && typeof conn === 'object' && conn.edges) keepPage(conn, ctx);
    for (var k in node) {
      var v = node[k];
      if (v && typeof v === 'object') walk(v, depth + 1, ctx);
    }
  }

  function keepPage(conn, ctx) {
    var source = (ctx && ctx.source) || (conn.pagination_source === 'following' || !conn.pagination_source ? 'following' : '');
    if (!feed.pages[source]) return;
    var items = [];
    for (var i = 0; i < conn.edges.length; i++) {
      var m = conn.edges[i] && conn.edges[i].node && conn.edges[i].node.media;
      if (m && m.code && m.user) items.push(m);
    }
    var info = conn.page_info || {};
    var key = ctx && typeof ctx.after === 'string' ? ctx.after : '';
    feed.pages[source][key] = { items: items, end: info.end_cursor || null, more: !!info.has_next_page };
    feed.version++;
  }

  function scan(text, ctx) {
    if (!text || (text.indexOf('is_private') === -1 && text.indexOf('timeline__connection') === -1 &&
        text.indexOf('reels_tray') === -1)) return;
    // Some responses are several JSON documents in a row, or start with "for (;;);".
    var parts = text.replace(/^for \(;;\);/, '').split(/\n(?=\{)/);
    for (var i = 0; i < parts.length; i++) {
      try { walk(JSON.parse(parts[i]), 0, ctx); } catch (e) {}
    }
  }

  /* ---------- 3. Requests ---------- */
  var SESSION_FIELDS = ['av', '__d', '__user', '__a', '__hs', 'dpr', '__ccg', '__rev', '__s', '__hsi', '__dyn',
    '__csr', '__hsdp', '__hblp', '__sjsp', '__comet_req', 'fb_dtsg', 'jazoest', 'lsd', '__spin_r', '__spin_b',
    '__spin_t', '__crn'];

  function headersObject(h) {
    var out = {};
    if (!h) return out;
    if (typeof h.forEach === 'function' && !Array.isArray(h)) { h.forEach(function (v, k) { out[k.toLowerCase()] = v; }); return out; }
    if (Array.isArray(h)) { h.forEach(function (p) { out[String(p[0]).toLowerCase()] = p[1]; }); return out; }
    for (var k in h) out[k.toLowerCase()] = h[k];
    return out;
  }

  // Looks at one outgoing request. Returns the context its response should be read with.
  function inspect(url, body, headers) {
    var ctx = { after: '' };
    if (typeof body !== 'string' || String(url).indexOf('graphql') === -1) return ctx;
    var p;
    try { p = new URLSearchParams(body); } catch (e) { return ctx; }
    if (p.get('fb_dtsg')) {
      var common = {};
      SESSION_FIELDS.forEach(function (f) { if (p.has(f)) common[f] = p.get(f); });
      var first = !feed.common;
      feed.common = common;
      // The Home feeds can start loading now (extras.js).
      if (first && window.__flKick) setTimeout(window.__flKick, 0);
    }
    var vars = null;
    try { vars = JSON.parse(p.get('variables') || 'null'); } catch (e) {}
    // Instagram's like and unlike requests: keep their current id and headers, so the Friends
    // feed's heart sends exactly what Instagram's own button sends (extras.js, section 7).
    var fname = p.get('fb_api_req_friendly_name') || '';
    var likeKind = /LikeMediaXIGLikeMutation$/.test(fname) ? 'like' : /LikeMediaXIGUnlikeMutation$/.test(fname) ? 'unlike' : '';
    if (likeKind && p.get('doc_id')) {
      var hs = headersObject(headers);
      delete hs['x-csrftoken']; delete hs['x-fb-lsd']; delete hs['x-fb-entry-nonce'];
      // Its other variables too (all but the post itself): Instagram refuses it without them.
      var extra = {};
      for (var vk in (vars || {})) if (vk !== 'input') extra[vk] = vars[vk];
      try { localStorage.setItem('following.likeTpl.' + likeKind, JSON.stringify({ vars: extra, name: fname, doc: p.get('doc_id'), url: String(url), headers: hs, caller: p.get('fb_api_caller_class') || 'RelayModern' })); } catch (e) {}
    }
    // Instagram's profile request (follower count and bio): kept the same way, so the Home feeds
    // can look up the accounts in them (extras.js, section 7).
    if (fname === 'PolarisProfilePageContentQuery' && p.get('doc_id') && vars) {
      var ph = headersObject(headers);
      delete ph['x-csrftoken']; delete ph['x-fb-lsd']; delete ph['x-fb-entry-nonce'];
      try { localStorage.setItem('following.profileTpl', JSON.stringify({ name: fname, doc: p.get('doc_id'), url: String(url), headers: ph, caller: p.get('fb_api_caller_class') || 'RelayModern', vars: vars })); } catch (e) {}
    }
    if (vars && p.get('doc_id') && (vars.variant === 'home' || (vars.data && vars.data.pagination_source === 'following'))) {
      ctx.after = typeof vars.after === 'string' ? vars.after : '';
      ctx.source = vars.variant === 'home' ? 'home' : 'following';
      // Learn the request from Instagram's own Following "load more" (the Friends feed's own
      // ranked requests are built from it, so they are not stored).
      if (ctx.source === 'following') {
        // Seen live on this page: its session fields are current (a stored one goes stale).
        feed.live = true;
        feed.template = { url: String(url), body: body, headers: headersObject(headers) };
        try { localStorage.setItem('following.feedTemplate', JSON.stringify(feed.template)); } catch (e) {}
      }
    }
    return ctx;
  }

  // Instagram's "seen" for a repost hidden in a stack (extras.js keeps window.__flNoSeen): not
  // sent, unless that person's stories were opened from their profile.
  function blockedSeen(body) {
    try {
      if (window.__flFromProfile || !window.__flNoSeen || typeof body !== 'string') return false;
      var p = new URLSearchParams(body);
      if (!/SeenMutation$/.test(p.get('fb_api_req_friendly_name') || '')) return false;
      var v = JSON.parse(p.get('variables') || '{}');
      var id = String(v.reelMediaId || (v.input && v.input.reel_media_id) || '');
      return !!(id && window.__flNoSeen[id]);
    } catch (e) { return false; }
  }

  var origFetch = window.fetch;
  window.__flFetch = origFetch;
  if (origFetch) {
    window.fetch = function (input, init) {
      var url = typeof input === 'string' ? input : (input && input.url) || '';
      if (blockedSeen(init && init.body)) {
        return Promise.resolve(new Response('{"data":{}}', { status: 200, headers: { 'content-type': 'application/json' } }));
      }
      var ctx = { after: '' };
      try { ctx = inspect(url, init && init.body, init && init.headers); } catch (e) {}
      var p = origFetch.apply(this, arguments);
      p.then(function (res) {
        try {
          var type = res.headers.get('content-type') || '';
          if (type.indexOf('json') !== -1 || type.indexOf('javascript') !== -1 || type.indexOf('text') !== -1) {
            res.clone().text().then(function (t) { scan(t, ctx); }).catch(function () {});
          }
        } catch (e) {}
      }).catch(function () {});
      return p;
    };
  }

  var origOpen = XMLHttpRequest.prototype.open;
  var origSetHeader = XMLHttpRequest.prototype.setRequestHeader;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__flUrl = url;
    this.__flHeaders = {};
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.setRequestHeader = function (k, v) {
    try { this.__flHeaders[String(k).toLowerCase()] = v; } catch (e) {}
    return origSetHeader.apply(this, arguments);
  };
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function (body) {
    var xhr = this;
    if (blockedSeen(body)) {
      // Answered here, as if Instagram had said OK.
      try {
        Object.defineProperty(xhr, 'readyState', { value: 4 });
        Object.defineProperty(xhr, 'status', { value: 200 });
        Object.defineProperty(xhr, 'responseText', { value: '{"data":{}}' });
        Object.defineProperty(xhr, 'response', { value: '{"data":{}}' });
      } catch (e) {}
      setTimeout(function () {
        ['readystatechange', 'load', 'loadend'].forEach(function (t) { xhr.dispatchEvent(new Event(t)); });
      }, 0);
      return;
    }
    var ctx = { after: '' };
    try { ctx = inspect(xhr.__flUrl, body, xhr.__flHeaders); } catch (e) {}
    this.addEventListener('load', function () {
      try {
        if (xhr.responseType === '' || xhr.responseType === 'text') scan(xhr.responseText, ctx);
        else if (xhr.responseType === 'json') walk(xhr.response, 0, ctx);
      } catch (e) {}
    });
    return origSend.apply(this, arguments);
  };

  // The first page, built into the HTML.
  document.addEventListener('DOMContentLoaded', function () {
    var scripts = document.querySelectorAll('script[type="application/json"]');
    for (var i = 0; i < scripts.length; i++) scan(scripts[i].textContent, { after: '', source: location.search.indexOf('variant=following') !== -1 ? 'following' : 'home' });
  });
})();
