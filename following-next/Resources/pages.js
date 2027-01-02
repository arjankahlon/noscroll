/*
 * Following: tweaks to Instagram's own pages (Search, Messages, Profile, and a post, profile or
 * comments opened over the app). Home isn't here: the app draws it itself.
 *
 * Each step looks for one thing and runs only on the pages that can have it, shortly after the page
 * changes. If Instagram changes its pages, this file and instagram.json are the places to look.
 */
(function () {
  if (window.__flPages) return;
  window.__flPages = true;
  var TAB = window.__FL_TAB || 'over';
  function S(key) { var f = window.__FL; return !f || f[key] !== false; }
  function post(msg) { try { window.webkit.messageHandlers.following.postMessage(msg); } catch (e) {} }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function cookie(name) { var m = new RegExp('(?:^|; )' + name + '=([^;]*)').exec(document.cookie); return m ? decodeURIComponent(m[1]) : ''; }
  function isAuthPage() { return /^\/(accounts|challenge|oauth|emailsignup)\b/.test(location.pathname) || !!document.querySelector('input[type="password"]'); }
  (function () {
    var st = document.createElement('style');
    st.textContent = ':root{--fl-strong:#000;--fl-muted:#737373}@media (prefers-color-scheme: dark){:root{--fl-strong:#f5f5f5;--fl-muted:#a8a8a8}}';
    (document.head || document.documentElement).appendChild(st);
  })();

  // Instagram's own account actions (the same requests its site sends).
  // A "Mute account" row in one of Instagram's menus. The app asks Instagram and does the muting.
  var muteRow = null;
  window.__flMute = function (r) { if (muteRow && muteRow.username === r.username) muteRow.answer(r); };
  function makeMuteRow(row, leaf, username) {
    var muted = null, busy = false;
    leaf.textContent = 'Mute account';
    muteRow = { username: username, answer: function (r) {
      if (!busy) { if (r.ok) { muted = r.muted; leaf.textContent = muted ? 'Unmute account' : 'Mute account'; } return; }
      busy = false;
      if (!r.ok) { leaf.textContent = "Couldn't do that, try again"; return; }
      muted = r.muted;
      leaf.textContent = muted ? 'Muted' : 'Unmuted';
      setTimeout(function () { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', keyCode: 27, bubbles: true })); }, 700);
    } };
    post({ type: 'muteState', username: username });
    row.__flTap = function () {
      if (busy) return;
      busy = true;
      leaf.textContent = muted ? 'Unmuting…' : 'Muting…';
      post({ type: 'mute', username: username, on: !muted });
    };
    row.addEventListener('click', function (e) { e.preventDefault(); e.stopPropagation(); row.__flTap(); }, true);
  }

  // Instagram's home page has no place here: a tab goes back to its start, an opened page closes.
  var START = { search: S('explorePage') ? '/explore/' : '/explore/search/', messages: '/direct/inbox/' };
  function homeStep() {
    if (location.pathname !== '/') return;
    if (TAB === 'over') post({ type: 'close' });
    else if (TAB === 'profile') post({ type: 'ownProfile' });
    else if (START[TAB]) location.replace(START[TAB]);
  }
  // Its Back button leads to its home page when there's no page before: close instead.
  document.addEventListener('click', function (e) {
    var b = e.target && e.target.closest && e.target.closest('[role="button"],button,a');
    if (!b || !b.querySelector('svg[aria-label="Back"]') || b.querySelectorAll('svg').length > 1) return;
    e.preventDefault(); e.stopPropagation(); e.stopImmediatePropagation();
    post({ type: 'back' });
  }, true);

  /* ---------- Stories open in the app's own viewer ---------- */
  // Someone's ring (a profile, a post, search, a chat) or a link to a story. Highlights and a story
  // page the app itself loaded (yours, or something to answer) stay Instagram's.
  var loadedStory = /^\/stories\//.test(location.pathname);
  function storyIn(path) {
    var m = /^(?:https:\/\/(?:www\.)?instagram\.com)?\/stories\/([A-Za-z0-9._]+)(?:\/(\d+))?/.exec(path || '');
    return m && m[1] !== 'highlights' ? { type: 'story', username: m[1], pk: m[2] || '' } : null;
  }
  function rings() {
    return [].filter.call(document.querySelectorAll('[role="button"] > canvas'), function (c) { return !c.closest('a[href*="/stories/highlights/"]') && ringName(c); });
  }
  function ringName(c) {
    var i = c.parentElement.querySelector('img[alt]'), m = i && /^([A-Za-z0-9._]+)['’]s profile picture$/.exec(i.alt);
    return m ? m[1] : '';
  }
  document.addEventListener('click', function (e) {
    var t = e.target;
    if (loadedStory || !t || !t.closest) return;
    var a = t.closest('a[href]'), s = a && storyIn(a.getAttribute('href'));
    if (!s && !(a && /\/stories\/highlights\//.test(a.getAttribute('href')))) {
      for (var b = t.closest('[role="button"]'), up = 0; b && up < 3 && !s; b = b.parentElement && b.parentElement.closest('[role="button"]'), up++) {
        var c = b.querySelector(':scope > canvas');
        if (c && ringName(c)) s = { type: 'story', username: ringName(c), pk: '' };
      }
    }
    if (!s) return;
    e.preventDefault(); e.stopPropagation(); e.stopImmediatePropagation();
    post(s);
  }, true);
  // Instagram got to its viewer some other way: back out of it, and open the app's.
  var handled = '';
  function storyRouteStep() {
    var s = !loadedStory && storyIn(location.pathname);
    if (!s) { handled = ''; return; }
    if (handled === s.username) return;
    handled = s.username;
    history.back();
    post(s);
  }
  // Rings follow what was watched in the app: true is unseen, 'close' is unseen and for Close Friends, false is seen.
  function ringStep() {
    var fresh = rings().filter(function (c) { return !c.__flRing; });
    if (!fresh.length) return;
    fresh.forEach(function (c) { c.__flRing = true; });
    post({ type: 'rings' });
  }
  window.__flRingNames = function () { return rings().map(ringName).filter(function (n, i, a) { return a.indexOf(n) === i; }); };
  window.__flRings = function (how) {
    rings().forEach(function (c) {
      var on = how[ringName(c)], g = c.getContext('2d');
      if (on === undefined || !g) return;
      g.save();
      g.setTransform(1, 0, 0, 1, 0, 0);
      g.globalCompositeOperation = 'source-in';   // the ring that's there, in another colour
      if (on) {
        var p = g.createLinearGradient(0, c.height, c.width, 0);
        if (on === 'close') { p.addColorStop(0, '#a6e03a'); p.addColorStop(1, '#1cb854'); }
        else { p.addColorStop(0, '#fdc926'); p.addColorStop(0.45, '#fb3958'); p.addColorStop(1, '#c837ab'); }
        g.fillStyle = p;
      } else g.fillStyle = matchMedia('(prefers-color-scheme: dark)').matches ? '#363636' : '#dbdbdb';
      g.fillRect(0, 0, c.width, c.height);
      g.restore();
    });
  };

  /* ---------- 3. Instagram's own bottom bar ---------- */
  var bottomBar = null;

  function findBottomBar() {
    if (bottomBar && document.contains(bottomBar)) return bottomBar;
    // Instagram's bar is the last row of a full-height column (not position: fixed). Start at an
    // icon in the bottom half of the screen and climb to the largest box that is still a short,
    // full-width strip touching the bottom edge.
    var vh = window.innerHeight, vw = window.innerWidth;
    var icons = document.querySelectorAll('svg[aria-label="Home"], a[href="/direct/inbox/"], a[href="/"]');
    for (var i = 0; i < icons.length; i++) {
      var start = icons[i].getBoundingClientRect();
      if (start.top < vh / 2 || start.height === 0) continue;
      var node = icons[i], best = null;
      for (var d = 0; d < 14 && node && node !== document.body; d++) {
        var r = node.getBoundingClientRect();
        // 220: the bar plus the space Instagram adds under it for the home indicator.
        if (r.height > 220) break;
        if (r.bottom >= vh - 4 && r.width >= vw * 0.9) best = node;
        node = node.parentElement;
      }
      if (best) { bottomBar = best; return best; }
    }
    return null;
  }

  function hideBottomBar() {
    var bar = findBottomBar();
    if (bar && bar.style.display !== 'none') bar.style.setProperty('display', 'none', 'important');
  }

  /* ---------- "Use the app" banners ---------- */
  var APP_PROMPT = /^(Use the app|Open app|Open the app|Get the app|Open Instagram)$/i;
  function hideAppPrompts() {
    var els = document.querySelectorAll('button, div[role="button"], a[href*="itunes"], a[href*="apps.apple"], a[href*="instagram://"]');
    for (var i = 0; i < els.length; i++) {
      var e = els[i], t = e.textContent || '';
      if (t.length > 20 || !APP_PROMPT.test(t.trim())) continue;
      var node = e, target = e;
      for (var d = 0; d < 6 && node && node !== document.body; d++) {
        if (getComputedStyle(node).position === 'fixed') { target = node; break; }
        node = node.parentElement;
      }
      target.style.setProperty('display', 'none', 'important');
    }
  }

  /* ---------- 5. Search ---------- */
  // Marks the Search page on <html> so rules in instagram.json can apply to it alone
  // (the engine's CSS rules otherwise apply on every page).
  function routeMarkStep() {
    var route = location.pathname.indexOf('/explore/search') === 0 ? 'search' : '';
    var root = document.documentElement;
    if ((root.getAttribute('data-fl-route') || '') !== route) {
      if (route) root.setAttribute('data-fl-route', route); else root.removeAttribute('data-fl-route');
    }
  }

  var focused = false;
  function focusSearch() {
    if (focused || TAB !== 'search' || location.pathname.indexOf('/explore/search') !== 0) return;
    var input = document.querySelector('input[type="search"], input[placeholder*="Search" i], input[aria-label*="Search" i]');
    if (input) { input.focus(); focused = true; }
  }
  // A post opened from the feed's share button: tap Instagram's Share on it once it's there.
  var shareTried = 0;
  function shareStep() {
    if (TAB !== 'over' || !/^\/p\//.test(location.pathname) || location.search.indexOf('fl_share=1') === -1) return;
    if (window.__flShareDone || shareTried > 40) return;
    shareTried++;
    var svg = document.querySelector('svg[aria-label="Share"]');
    var btn = svg && (svg.closest('[role="button"],button,a') || svg.parentElement);
    if (!btn) return;
    window.__flShareDone = true;
    btn.click();
  }
  // Instagram's Share dialog: only "Copy link" and "iMessage" along the bottom (no WhatsApp,
  // Messenger, Facebook, Threads, Email, X or "See all").
  var SHARE_HIDE = { 'WhatsApp': 1, 'Messenger': 1, 'Facebook': 1, 'Threads': 1, 'Email': 1, 'X': 1, 'See all': 1 };
  function shareAppsStep() {
    var titles = document.querySelectorAll('[role="dialog"] svg title, [role="dialog"] span');
    for (var i = 0; i < titles.length; i++) {
      if (!SHARE_HIDE[titles[i].textContent.trim()]) continue;
      // The app's tile: the box whose parent holds the whole row.
      var n = titles[i].parentNode;
      while (n && n.parentElement && n.parentElement.childElementCount < 5) n = n.parentElement;
      if (n && n.style && n.style.display !== 'none') n.style.setProperty('display', 'none', 'important');
    }
  }
  // Unread chats, for the red badge on the Messages tab: chats with something unread, not messages.
  // Instagram's page puts the number in its title: "(1) Instagram ...".
  var lastDm = -1;
  function dmBadgeStep() {
    var m = /^\((\d+)\+?\)/.exec(document.title), n = m ? parseInt(m[1], 10) : 0;
    if (n === lastDm) return;
    lastDm = n;
    post({ type: 'badge', count: n });
  }
  // Your own profile, tapped again in the tab bar: has anything worth reloading for changed?
  // Only your posts (their number) and your profile picture count, not followers. Compares
  // the page as loaded with a fresh copy of it from Instagram (its summary: "7 Posts", and the
  // picture's file). "changed", "same", or "unknown" if it can't tell.
  window.__flProfileChanged = async function () {
    var sig = function (desc, img) {
      var posts = /([\d,.]+[KM]?) Posts?/i.exec(desc || '');
      var file = (img || '').split('?')[0].split('/').pop();
      return posts && file ? posts[1] + '|' + file : null;
    };
    var meta = function (doc, prop) { var m = doc.querySelector('meta[property="' + prop + '"]'); return m && m.content; };
    var now = sig(meta(document, 'og:description'), meta(document, 'og:image'));
    try {
      var html = await (await fetch(location.pathname, { credentials: 'include' })).text();
      var doc = new DOMParser().parseFromString(html, 'text/html');
      var fresh = sig(meta(doc, 'og:description'), meta(doc, 'og:image'));
      if (!now || !fresh) return 'unknown';
      return now === fresh ? 'same' : 'changed';
    } catch (e) { return 'unknown'; }
  };

  // Your own profile (Profile tab): zoomed in like Instagram's app, where exactly five highlights
  // fit across before the row scrolls. The zoom is worked out from the row itself (so it fits
  // any iPhone width): the sixth highlight starts right at the screen's edge. The profile
  // picture is then set to PIC_SIZE points across.
  var PIC_SIZE = 86;
  function ownProfileLookStep() {
    if (TAB !== 'profile') return;
    settingsIconStep();
    var main = document.querySelector('main');
    if (!main) return;
    var own = !!document.querySelector('main a[href="/accounts/edit/"]') ||
      [].some.call(document.querySelectorAll('main [role="button"], main a, main button'), function (b) {
        return (b.textContent || '').trim() === 'Edit profile';
      });
    if (!own) {
      if (main.style.zoom) main.style.removeProperty('zoom');
      delete main.dataset.flSized;   // back on your profile later: worked out again
      main.__flWait = 0;
      main.__flPicZ = 0;
      return;
    }
    // The page's zoom and the picture's: worked out once, from measurements taken before any
    // zoom, and never adjusted again. (Adjusting them again and again from fresh measurements
    // made the whole top of the page, and the picture, grow every second on some iPhones,
    // where measured sizes don't follow the zoom.) Waits for the highlights (up to ~4 s).
    if (!main.dataset.flSized) {
      main.__flWait = (main.__flWait || 0) + 1;
      var links = main.querySelectorAll('a[href*="/stories/highlights/"]');
      var pic0 = main.querySelector('header img[alt*="profile picture" i]') || main.querySelector('header img');
      if ((links.length >= 6 && pic0) || main.__flWait > 4) {
        var mainZ = 1.1;   // fewer than six highlights: nothing to line up, same look
        if (links.length >= 6) {
          var left0 = (links[5].closest('li') || links[5]).getBoundingClientRect().left;
          if (left0 > 0) mainZ = Math.max(1, Math.min(1.3, window.innerWidth / left0));
        }
        var picZ = 1, w0 = pic0 ? pic0.getBoundingClientRect().width : 0;
        if (w0 > 0) picZ = Math.max(0.8, Math.min(1.2, PIC_SIZE / (w0 * mainZ)));
        main.dataset.flSized = '1';
        main.style.zoom = String(Math.round(mainZ * 1000) / 1000);
        main.__flPicZ = picZ;
        // Drawn and sized: the app can drop its saved picture of this page (and take a new one).
        setTimeout(function () { post({ type: 'profileReady' }); }, 300);
      }
    }
    // Less empty space above the picture: no gap above the header, and no "Note..." bubble
    // (it also reserved a band of space above the picture).
    var header = main.querySelector('header');
    if (header && !header.dataset.flTight) {
      header.dataset.flTight = '1';
      header.style.setProperty('margin-top', '0', 'important');
    }
    if (header) {
      var note = [].filter.call(header.querySelectorAll('div, span'), function (e) {
        return e.childElementCount === 0 && /^Note\.\.\.$/.test((e.textContent || '').trim());
      })[0];
      // The bubble: the box around the text that's still small (not the picture's column).
      var bubble = note, nb = null;
      for (var q = 0; q < 6 && bubble; q++) {
        var br = bubble.getBoundingClientRect();
        if (br.width > 0 && br.width < 140 && br.height < 60) nb = bubble;
        bubble = bubble.parentElement;
      }
      if (nb && nb.style.display !== 'none') nb.style.setProperty('display', 'none', 'important');
      // Its wrapper kept the band of space too: in the picture's column, hide everything that
      // isn't the picture.
      var pimg = header.querySelector('img');
      var colm = pimg, pcol = null;
      for (var c = 0; c < 10 && colm && colm !== header; c++) {
        colm = colm.parentElement;
        if (colm && colm.getBoundingClientRect().width < window.innerWidth / 2) pcol = colm;
      }
      if (pcol && nb) {
        [].forEach.call(pcol.querySelectorAll('*'), function (e) {
          if (e.contains(pimg) || pimg.contains(e) || e.style.display === 'none') return;
          if (e.contains(nb) || nb.contains(e)) e.style.setProperty('display', 'none', 'important');
        });
      }
    }
    // The stats (posts / followers / following): spread across, clear of the right edge.
    if (header) {
      var stat = [].filter.call(header.querySelectorAll('a, span, div, li'), function (e) {
        return e.textContent.length < 30 && /following\s*$/.test(e.textContent.trim());
      }).pop();
      var row = stat;
      for (var k = 0; k < 4 && row; k++) {
        row = row.parentElement;
        if (row && row.childElementCount === 3 && getComputedStyle(row).display === 'flex') break;
      }
      if (row && row.childElementCount === 3 && !row.dataset.flStats) {
        row.dataset.flStats = '1';
        // Full width of its column, the three spread evenly, clear of the right edge.
        row.style.setProperty('width', '100%', 'important');
        row.style.setProperty('box-sizing', 'border-box', 'important');
        row.style.setProperty('justify-content', 'space-between', 'important');
        row.style.setProperty('padding-right', '16px', 'important');
        row.style.setProperty('gap', '10px', 'important');
        [].forEach.call(row.querySelectorAll('*'), function (e) { e.style.setProperty('white-space', 'nowrap', 'important'); });
      }
    }
    // The profile picture, PIC_SIZE points across.
    var pic = main.querySelector('header img[alt*="profile picture" i]') || main.querySelector('header img');
    if (pic) {
      if (!pic.__flBox) {
        var box = pic, best = null;
        for (var i = 0; i < 5 && box && box !== main; i++) {
          box = box.parentElement;
          var r = box && box.getBoundingClientRect();
          if (r && r.width < innerWidth / 2.5) best = box;
        }
        pic.__flBox = best;
      }
      var b = pic.__flBox;
      // Its zoom was worked out along with the page's (above); applied once.
      if (b && !b.dataset.flPic && main.__flPicZ) {
        b.dataset.flPic = '1';
        if (Math.abs(main.__flPicZ - 1) > 0.01) b.style.zoom = String(Math.round(main.__flPicZ * 1000) / 1000);
      }

    }
  }
  // Feedback from the refresh page: the author's profile opened with ?fl_dm=1. Tap its "Message"
  // button once, which opens the chat here (nothing is sent).
  var dmTried = 0;
  function feedbackDmStep() {
    if (TAB !== 'messages' || location.search.indexOf('fl_dm=1') === -1 || window.__flDmDone || dmTried > 40) return;
    dmTried++;
    var btn = [].filter.call(document.querySelectorAll('main [role="button"], main button, main a'), function (b) {
      return (b.textContent || '').trim() === 'Message';
    })[0];
    if (!btn) return;
    window.__flDmDone = true;
    btn.click();
  }

  // Your profile (Profile tab): a Following icon in the top right (where Threads was) that opens
  // the app's settings.
  function settingsIconStep() {
    var own = !!document.querySelector('main a[href="/accounts/edit/"]') ||
      [].some.call(document.querySelectorAll('main [role="button"], main a, main button'), function (b) {
        return (b.textContent || '').trim() === 'Edit profile';
      });
    var btn = document.getElementById('fl-settings');
    var info = document.getElementById('fl-info');
    if (!own) { if (btn) btn.remove(); if (info) info.remove(); return; }
    if (btn) return;
    // Level with the settings gear in the top left.
    var gear = document.querySelector('svg[aria-label="Options"], svg[aria-label="Settings"]');
    var top = gear ? gear.getBoundingClientRect() : null;
    btn = document.createElement('button');
    btn.id = 'fl-settings';
    btn.type = 'button';
    btn.setAttribute('aria-label', 'Following settings');
    btn.style.cssText = 'all:unset;position:absolute;right:16px;width:28px;height:28px;z-index:2147483000;cursor:pointer;-webkit-tap-highlight-color:transparent;top:' +
      (top && top.height ? Math.round(top.top + top.height / 2 - 14 + window.scrollY) : 10) + 'px';
    btn.innerHTML = '<svg viewBox="0 0 28 28" width="28" height="28" aria-hidden="true"><defs><linearGradient id="flg" x1="0" y1="0" x2="0" y2="1">' +
      '<stop offset="0" stop-color="#6A36C2"/><stop offset=".3" stop-color="#B22FA8"/><stop offset=".55" stop-color="#E1306C"/><stop offset=".8" stop-color="#F77737"/><stop offset="1" stop-color="#FCB045"/></linearGradient></defs>' +
      '<rect width="28" height="28" rx="7" fill="url(#flg)"/><g fill="#fff"><rect x="6.4" y="9.2" width="13.7" height="1.9" rx=".95"/><rect x="6.4" y="13.1" width="13.7" height="1.9" rx=".95"/><rect x="6.4" y="17" width="8.8" height="1.9" rx=".95"/></g></svg>';
    document.body.appendChild(btn);
    // To its left, (i): the app's "How to refresh" page.
    info = document.createElement('button');
    info.id = 'fl-info';
    info.type = 'button';
    info.setAttribute('aria-label', 'How to refresh');
    info.textContent = 'i';
    info.style.cssText = 'all:unset;position:absolute;right:56px;width:22px;height:22px;z-index:2147483000;display:flex;align-items:center;justify-content:center;' +
      'border:2px solid var(--fl-strong);border-radius:50%;box-sizing:border-box;color:var(--fl-strong);font:700 13px/1 Georgia,serif;cursor:pointer;-webkit-tap-highlight-color:transparent;top:' +
      (parseInt(btn.style.top, 10) + 3) + 'px';
    document.body.appendChild(info);
  }

  // The Messages list: no back arrow (it led somewhere odd).
  function inboxBackStep() {
    if (TAB !== 'messages' || !/^\/direct\/inbox\/?$/.test(location.pathname)) return;
    var back = document.querySelector('svg[aria-label="Back"]');
    var b = back && (back.closest('a,[role="button"],button') || back.parentElement);
    if (b && b.style.visibility !== 'hidden') b.style.setProperty('visibility', 'hidden', 'important');
  }

  // A profile's picture, full screen (as in Instagram's app): hold it on any profile, or tap it
  // when it has no story (with a story, a tap still opens the story; on your own profile, a tap
  // still changes your photo). The picture on the page is already full size. Tap to close.
  function headerPic() {
    var imgs = document.querySelectorAll('main img[alt$="profile picture"]');
    for (var i = 0; i < imgs.length; i++) {
      var r = imgs[i].getBoundingClientRect();
      if (r.width >= 56 && r.top < 400) return imgs[i];
    }
    return null;
  }
  function showPic(src) {
    if (!src || document.getElementById('fl-pic')) return;
    var box = el('div');
    box.id = 'fl-pic';
    var img = el('img');
    img.src = src;
    img.alt = '';
    box.appendChild(img);
    box.__flTap = function () {
      box.classList.remove('on');
      setTimeout(function () { box.remove(); }, 220);
    };
    box.onclick = box.__flTap;
    document.body.appendChild(box);
    requestAnimationFrame(function () { requestAnimationFrame(function () { box.classList.add('on'); }); });
  }
  var picPress = null;
  document.addEventListener('touchstart', function (e) {
    picPress = null;
    var t = e.touches && e.touches[0];
    if (!t || e.touches.length !== 1 || document.getElementById('fl-pic')) return;
    var pic = headerPic();
    if (!pic) return;
    var r = pic.getBoundingClientRect();
    if (t.clientX < r.left || t.clientX > r.right || t.clientY < r.top || t.clientY > r.bottom) return;
    pic.style.webkitTouchCallout = 'none';
    var p = picPress = { x: t.clientX, y: t.clientY, pic: pic, held: false };
    p.timer = setTimeout(function () {
      if (picPress !== p) return;
      p.held = true;
      post({ type: 'tap' });
      showPic(pic.currentSrc || pic.src);
    }, 400);
  }, { capture: true, passive: true });
  document.addEventListener('touchmove', function (e) {
    var t = e.touches && e.touches[0];
    if (picPress && !picPress.held && t && (Math.abs(t.clientX - picPress.x) > 10 || Math.abs(t.clientY - picPress.y) > 10)) {
      clearTimeout(picPress.timer);
      picPress = null;
    }
  }, { capture: true, passive: true });
  document.addEventListener('touchend', function (e) {
    var p = picPress;
    picPress = null;
    if (!p) return;
    clearTimeout(p.timer);
    // Held: the picture is already open; the lift shouldn't also tap the page underneath.
    if (p.held) { e.preventDefault(); e.stopPropagation(); return; }
    // A tap: only when the picture is just a link to this same profile (no story, not yours).
    var a = p.pic.closest('a[href]');
    if (!a || p.pic.closest('[role="button"],button')) return;
    var path = function (s) { return s.replace(/^https?:\/\/[^/]+/, '').replace(/[?#].*$/, '').replace(/\/+$/, ''); };
    if (path(a.getAttribute('href') || '') !== path(location.pathname)) return;
    e.preventDefault();
    e.stopPropagation();
    showPic(p.pic.currentSrc || p.pic.src);
  }, true);
  var NORMAL_RATE = 1.01;   // keeps Safari's pitch correction on, so switching to 2x is seamless
  function setRateKeepingSpot(v, rate) { if (v.playbackRate !== rate) { v.defaultPlaybackRate = rate; v.playbackRate = rate; } }
  // The app's own floating buttons (settings icon, 2× speed): Instagram's page swallows their
  // taps, so a tap is caught on the whole document first (as for the heart).
  var ownTapStart = null;
  document.addEventListener('touchstart', function (e) {
    var t = e.touches && e.touches[0];
    ownTapStart = t ? { x: t.clientX, y: t.clientY } : null;
  }, { capture: true, passive: true });
  document.addEventListener('touchend', function (e) {
    var b = e.target && e.target.closest && e.target.closest('#fl-settings, #fl-info, #fl-speed, .fl-mute-row, #fl-confirm button, #fl-pic');
    var t = e.changedTouches && e.changedTouches[0];
    if (!b || !ownTapStart || !t || Math.abs(t.clientX - ownTapStart.x) > 10 || Math.abs(t.clientY - ownTapStart.y) > 10) return;
    e.preventDefault();
    e.stopPropagation();
    if (b.id === 'fl-settings') post({ type: 'showSettings' });
    else if (b.id === 'fl-info') post({ type: 'showGuide' });
    else if (b.classList.contains('fl-mute-row')) b.__flTap();
    else if (b.__flTap) b.__flTap(e);
  }, true);

  // Likes on Instagram's own pages (a profile's posts, a shared post, a story): a light tap for
  // each like, and before liking a post over a week old, a warning to confirm it. (The Home feed
  // is the app's own; its likes tap in toggleLike.)
  var likeLetThrough = null;
  function likeButtonOf(t) {
    var b = t && t.closest && t.closest('[role="button"],button');
    if (!b || b.closest('#fl-confirm')) return null;
    return b.querySelector('svg[aria-label="Like"]') ? b : null;
  }
  // The post's date: the nearest date above the button (each post on the page has its own).
  function postDateOf(b) {
    for (var n = b.parentElement; n && n !== document.body; n = n.parentElement) {
      var t = n.querySelector('time[datetime]');
      if (t) { var d = new Date(t.getAttribute('datetime')); return isNaN(d) ? null : d; }
    }
    return null;
  }
  function ageText(ms) {
    var day = 864e5, n, unit;
    if (ms >= 365 * day) { n = Math.floor(ms / (365 * day)); unit = 'year'; }
    else if (ms >= 30 * day) { n = Math.floor(ms / (30 * day)); unit = 'month'; }
    else { n = Math.floor(ms / (7 * day)); unit = 'week'; }
    return n + ' ' + unit + (n === 1 ? '' : 's');
  }
  function confirmOldLike(b, age) {
    confirmAction('This post is ' + ageText(age) + ' old. Are you sure you want to like it?', 'Like',
      function () { likeLetThrough = b; b.click(); });
  }
  // A small "Are you sure?" card: the action in red, Cancel in bold blue.
  function confirmAction(text, okLabel, onOk) {
    var old = document.getElementById('fl-confirm');
    if (old) old.remove();
    var box = el('div');
    box.id = 'fl-confirm';
    var card = el('div', 'card');
    card.appendChild(el('div', 'msg', text));
    var close = function () { box.classList.remove('on'); setTimeout(function () { box.remove(); }, 180); };
    var like = el('button', 'like', okLabel);
    var cancel = el('button', 'cancel', 'Cancel');
    like.__flTap = function () { close(); onOk(); };
    cancel.__flTap = close;
    like.onclick = like.__flTap;
    cancel.onclick = cancel.__flTap;
    card.appendChild(like);
    card.appendChild(cancel);
    box.appendChild(card);
    box.addEventListener('click', function (e) { if (e.target === box) close(); });
    document.body.appendChild(box);
    requestAnimationFrame(function () { box.classList.add('on'); });
  }
  (function () {
    var st = document.createElement('style');
    st.textContent = [
      '#fl-confirm{position:fixed;inset:0;z-index:2147483600;display:flex;align-items:center;justify-content:center;background:rgba(0,0,0,0);transition:background .18s}',
      '#fl-confirm.on{background:rgba(0,0,0,.4)}',
      '#fl-pic{position:fixed;inset:0;z-index:2147483600;display:flex;align-items:center;justify-content:center;background:rgba(0,0,0,0);-webkit-backdrop-filter:blur(0);backdrop-filter:blur(0);transition:background .2s,backdrop-filter .2s,-webkit-backdrop-filter .2s}',
      '#fl-pic.on{background:rgba(0,0,0,.55);-webkit-backdrop-filter:blur(18px);backdrop-filter:blur(18px)}',
      '#fl-pic img{width:min(78vw,360px);height:min(78vw,360px);border-radius:50%;object-fit:cover;transform:scale(.4);opacity:0;transition:transform .22s cubic-bezier(.2,.9,.3,1.15),opacity .18s;-webkit-touch-callout:none;-webkit-user-select:none;user-select:none}',
      '#fl-pic.on img{transform:none;opacity:1}',
      '#fl-confirm .card{width:270px;background:var(--fl-sheet,#fff);border-radius:14px;overflow:hidden;text-align:center;font:400 17px/1.3 -apple-system,system-ui,sans-serif;color:var(--fl-strong);transform:scale(1.1);opacity:0;transition:transform .18s,opacity .18s}',
      '#fl-confirm.on .card{transform:none;opacity:1}',
      '#fl-confirm .msg{padding:20px 16px 18px;font-size:15px;font-weight:600}',
      '#fl-confirm button{all:unset;display:block;width:100%;box-sizing:border-box;padding:12px;border-top:.5px solid rgba(127,127,127,.35);cursor:pointer;-webkit-tap-highlight-color:transparent}',
      '#fl-confirm button:active{background:rgba(127,127,127,.15)}',
      '#fl-confirm button.like{color:#ed4956}',
      '#fl-confirm button.cancel{color:#0095f6;font-weight:700}',
      '@media (prefers-color-scheme: dark){#fl-confirm .card{--fl-sheet:#262626}}'
    ].join('');
    (document.head || document.documentElement).appendChild(st);
  })();
  document.addEventListener('click', function (e) {
    var b = likeButtonOf(e.target);
    if (!b) return;
    if (likeLetThrough === b) { likeLetThrough = null; post({ type: 'like' }); return; }
    var when = /^\/stories\//.test(location.pathname) ? null : postDateOf(b);
    var age = when ? Date.now() - when.getTime() : 0;
    if (age > 7 * 864e5) {
      e.preventDefault();
      e.stopPropagation();
      e.stopImmediatePropagation();
      confirmOldLike(b, age);
      return;
    }
    post({ type: 'like' });
  }, true);

  // Repost: always asks first (it puts the post on your own profile for everyone to see).
  // Undoing a repost doesn't ask.
  var repostLetThrough = null;
  document.addEventListener('click', function (e) {
    var t = e.target && e.target.closest && e.target.closest('[role="button"],button');
    if (!t || t.closest('#fl-confirm')) return;
    // Only the Repost button itself: a tap that lands on a bigger box around a whole post or
    // reel (it can, when the reel's own overlay lets taps through, as with Apple's controls)
    // is something else, like the back arrow.
    var icon = t.querySelector('svg[aria-label="Repost"]');
    if (!icon || icon.closest('[role="button"],button') !== t || t.querySelectorAll('svg').length > 1) return;
    if (repostLetThrough === t) { repostLetThrough = null; return; }
    e.preventDefault();
    e.stopPropagation();
    e.stopImmediatePropagation();
    confirmAction('Are you sure you want to repost this? It will show on your profile.', 'Repost',
      function () { repostLetThrough = t; t.click(); });
  }, true);

  // 2× speed: a small button over a big playing video (a reel a friend sent, a post's video).
  // Tap to switch between 1× and 2×; the choice holds for the rest of this page's videos.
  // Swiping between a post's photos on Instagram's own pages (Explore, profiles, shared posts):
  // its arrows work but its swipe often doesn't in the app, so a sideways swipe presses the arrow,
  // unless the photos already moved by themselves.
  var swipe = null;
  function carouselOf(t) {
    for (var n = t; n && n !== document.body; n = n.parentElement) {
      if (n.querySelector && n.querySelector('button[aria-label="Next"], button[aria-label="Go back"]')) return n;
    }
    return null;
  }
  function slideSpot(box) {
    var ul = box.querySelector('ul');
    return ul ? [].map.call(ul.children, function (li) { return Math.round(li.getBoundingClientRect().left); }).join(',') : '';
  }
  document.addEventListener('touchstart', function (e) {
    swipe = null;
    if (!e.touches || e.touches.length !== 1) return;
    var t = e.target;
    if (!t || !t.closest || t.closest('[role="dialog"] video') || !t.closest('ul li')) return;
    var box = carouselOf(t);
    if (!box) return;
    swipe = { x: e.touches[0].clientX, y: e.touches[0].clientY, box: box, spot: slideSpot(box), at: Date.now() };
  }, { capture: true, passive: true });
  document.addEventListener('touchend', function (e) {
    var sw = swipe;
    swipe = null;
    var t = e.changedTouches && e.changedTouches[0];
    if (!sw || !t) return;
    var dx = t.clientX - sw.x, dy = t.clientY - sw.y;
    if (Math.abs(dx) < 40 || Math.abs(dx) < Math.abs(dy) * 1.5 || Date.now() - sw.at > 1200) return;
    setTimeout(function () {
      if (slideSpot(sw.box) !== sw.spot) return;   // Instagram's own swipe worked
      var b = sw.box.querySelector(dx < 0 ? 'button[aria-label="Next"]' : 'button[aria-label="Go back"]');
      if (b) b.click();
    }, 250);
  }, true);

  // A post page scrolls (to read the caption), and swiping up once you're at the bottom goes
  // back, as it did before posts could scroll. A post too short to scroll is at its bottom
  // straight away, so one swipe up goes back.
  var postSwipe = null;
  function atPostBottom() {
    var se = document.scrollingElement || document.documentElement;
    return Math.ceil(se.scrollTop + window.innerHeight) >= se.scrollHeight - 4;
  }
  document.addEventListener('touchstart', function (e) {
    postSwipe = null;
    if (!/^\/p\/[^/]+\/?$/.test(location.pathname) || !e.touches || e.touches.length !== 1) return;
    if (document.querySelector('[role="dialog"]')) return;   // comments, share sheet and the like
    var t = e.touches[0];
    postSwipe = { x: t.clientX, y: t.clientY, at: Date.now(), bottom: atPostBottom() };
  }, { capture: true, passive: true });
  document.addEventListener('touchend', function (e) {
    var s = postSwipe;
    postSwipe = null;
    var t = e.changedTouches && e.changedTouches[0];
    if (!s || !t || !s.bottom) return;
    var dy = t.clientY - s.y, dx = Math.abs(t.clientX - s.x);
    if (dy < -60 && dx < Math.abs(dy) && Date.now() - s.at < 1000) history.back();
  }, true);

  // Each new post or reel starts at 1×; the button always shows the speed of the video on screen.
  var playRate = NORMAL_RATE, ratePath = location.pathname;
  function samePage() {
    if (location.pathname !== ratePath) { ratePath = location.pathname; playRate = NORMAL_RATE; }
  }
  document.addEventListener('playing', function (e) {
    var v = e.target;
    samePage();
    if (v && v.tagName === 'VIDEO' && v.playbackRate !== playRate) v.playbackRate = playRate;
  }, true);
  function bigVideo() {
    var best = null, bestH = 0;
    [].forEach.call(document.querySelectorAll('video'), function (v) {
      var r = v.getBoundingClientRect();
      var top = Math.max(r.top, 80), bottom = Math.min(r.bottom, window.innerHeight - 80);
      if (r.height > 240 && bottom - top > bestH) { best = v; bestH = bottom - top; }
    });
    return best;
  }
  // Opened from a story that was playing this video: go on from the same spot (and speed). Instagram may
  // swap the video or start it over while the page settles, so it's checked for a moment after. The
  // first touch ends it: from then on the video is yours.
  window.__flResume = function (at, fast) {
    var path = function () { return location.pathname.replace(/\/+$/, ''); };
    var here = path(), began = Date.now(), set = 0, tries = 0, timer = null;
    function stop() { clearInterval(timer); document.removeEventListener('touchstart', stop, true); }
    function step() {
      if (path() !== here || Date.now() - began > 10000 || (set && Date.now() - set > 2500)) return stop();
      var v = bigVideo();
      if (!v || v.readyState < 1 || !(v.duration > 0)) return;
      if (fast) { samePage(); playRate = 2; if (v.playbackRate !== 2) setRateKeepingSpot(v, 2); }
      if (at < 1 || at > v.duration - 0.5) { if (!set) set = Date.now(); return; }
      if (!set || (v.currentTime < at - 1 && tries < 4)) {
        v.currentTime = at;
        tries++;
        if (!set) set = Date.now();
      }
    }
    document.addEventListener('touchstart', stop, { capture: true, passive: true });
    timer = setInterval(step, 50);
    step();
  };
  function showRate(btn, rate) {
    var two = rate > 1.5;
    btn.textContent = two ? '2×' : '1×';
    btn.style.background = two ? 'rgba(225,48,108,.9)' : 'rgba(0,0,0,.6)';
  }
  // The big video on Instagram's own pages (a post from Explore, a profile, a shared link):
  // Apple's own controls, with the scrubber, as in the Home feed. Instagram's layers stacked
  // over the video (its tap area, play icon, mute button) stop taking touches so the controls
  // get them. The 2× button stays on top.
  function useAppleControls(v) {
    if (!v.__flApple) {
      v.__flApple = true;
      v.setAttribute('playsinline', '');
      // Not until the first tap on the video: switched on, they show at once, so they'd cover
      // a video you just opened. After that, iOS shows and hides them as usual.
      v.addEventListener('touchend', function (e) {
        if (v.controls) return;
        var t = e.changedTouches && e.changedTouches[0];
        if (t && v.__flTouch && (Math.abs(t.clientX - v.__flTouch.x) > 10 || Math.abs(t.clientY - v.__flTouch.y) > 10)) return;   // a scroll
        v.controls = true;
      });
      v.addEventListener('touchstart', function (e) {
        var t = e.touches && e.touches[0];
        v.__flTouch = t ? { x: t.clientX, y: t.clientY } : null;
      }, { passive: true });
    }
    // Checked every time: Instagram adds its layers after the video.
    var vr = v.getBoundingClientRect();
    var overlaps = function (e) {
      var r = e.getBoundingClientRect();
      return r.width > 0 && r.left < vr.right && r.right > vr.left && r.top < vr.bottom && r.bottom > vr.top;
    };
    // Climb a few levels; at each, every other branch that covers the video (before or after
    // it): out of the way and out of sight, so there's one set of controls.
    // (Up to the box that's still about the video's own size, however deep the video sits.)
    for (var n = v, d = 0; n && n.parentElement && d < 14 && n !== document.body; n = n.parentElement, d++) {
      var pr = n.parentElement.getBoundingClientRect();
      if (pr.height > vr.height * 1.25 || pr.width > vr.width * 1.25) break;
      var kids = n.parentElement.children;
      for (var i = 0; i < kids.length; i++) {
        var s = kids[i];
        if (s === n || (s.id && s.id.indexOf('fl-') === 0) || s.style.visibility === 'hidden') continue;
        // (Instagram's layer can sit in a zero-height box that it spills out of: look inside.)
        if (!overlaps(s) && ![].some.call(s.querySelectorAll('div, button'), overlaps)) continue;
        s.style.setProperty('pointer-events', 'none', 'important');
        s.style.setProperty('visibility', 'hidden', 'important');
      }
    }
  }
  function speedButtonStep() {
    var btn = document.getElementById('fl-speed');
    samePage();
    // Not on stories (the story row, or a story open), only reels and videos.
    if (/^\/stories\//.test(location.pathname) || false) {
      if (btn) btn.style.display = 'none';
      return;
    }
    var cur = bigVideo();
    // Not in a chat (a reel someone sent you): that's Instagram's own viewer, left as it is.
    if (cur && !/^\/direct\//.test(location.pathname)) useAppleControls(cur);
    // In a chat, the viewer is a list you can swipe through to the next reels: the reel you
    // tapped stays put (Instagram can still move the list itself, to open the one you tapped).
    if (cur && /^\/direct\//.test(location.pathname)) {
      for (var sn = cur.parentElement; sn && sn !== document.body; sn = sn.parentElement) {
        if (/y/.test(getComputedStyle(sn).scrollSnapType || '')) {
          if (sn.style.overflowY !== 'hidden') sn.style.setProperty('overflow-y', 'hidden', 'important');
          break;
        }
      }
    }
    // Already playing at exactly 1× (it started before the page script saw it): 1.01×, so the
    // first tap of 2× is seamless too.
    if (cur && cur.playbackRate === 1 && playRate === NORMAL_RATE) cur.playbackRate = NORMAL_RATE;
    if (!btn) {
      btn = document.createElement('button');
      btn.id = 'fl-speed';
      btn.type = 'button';
      btn.style.cssText = 'all:unset;position:fixed;right:14px;top:140px;z-index:2147483000;min-width:44px;height:32px;padding:0 12px;box-sizing:border-box;' +
        'border-radius:16px;background:rgba(0,0,0,.6);color:#fff;font:700 15px/32px -apple-system,system-ui,sans-serif;text-align:center;-webkit-tap-highlight-color:transparent';
      btn.__flTap = function (e) {
        e.preventDefault(); e.stopPropagation();
        var v = bigVideo();
        playRate = (v ? v.playbackRate : playRate) > 1.5 ? NORMAL_RATE : 2;
        [].forEach.call(document.querySelectorAll('video'), function (x) { setRateKeepingSpot(x, playRate); });
        showRate(btn, playRate);
      };
      document.body.appendChild(btn);
    }
    if (cur) showRate(btn, cur.playbackRate);
    btn.style.display = cur && S('speedButton') ? 'block' : 'none';   // ("1×/2× speed button" in Settings)
    // Right under Instagram's mute button when it's in the top corner (a reel in a chat);
    // otherwise where it always is.
    var top = 140;
    if (cur) {
      [].some.call(document.querySelectorAll('svg[aria-label^="Audio is"]'), function (s) {
        var r = s.getBoundingClientRect();
        if (r.width === 0 || r.top < 0 || r.top > 160 || r.left < window.innerWidth - 90) return false;
        var box = (s.closest('[role="button"],button') || s).getBoundingClientRect();
        var bottom = box.height > 0 && box.height < 80 ? box.bottom : r.bottom + 8;   // its round button
        top = Math.round(bottom + 8);
        return true;
      });
    }
    if (btn.style.top !== top + 'px') btn.style.top = top + 'px';
  }
  // Whose profile this page is ('' for any other page, and for your own).
  function profileOf() {
    var mm = /^\/([A-Za-z0-9._]+)\/?(?:(?:reels|reposts|tagged)\/?)?$/.exec(location.pathname);
    var who = mm && !RESERVED.test(mm[1]) ? mm[1].toLowerCase() : '';
    if (!who || who === window.__FL_ME || document.querySelector('main header a[href="/accounts/edit/"]')) return '';
    return who;
  }
  // Someone's profile: no bar with their name at the top (it's right below), and everything moves up into its
  // place. The app puts its own Back button there.
  var profileTop = null;
  function profileTopStep() {
    var on = !!profileOf();
    // Your own tab, before the app knows your name: only once it's clear the page isn't yours.
    if (on && TAB === 'profile' && !window.__FL_ME && !document.querySelector('main header h2')) on = false;
    if (on === profileTop) return;
    profileTop = on;
    document.documentElement.classList.toggle('fl-profile', on);
    post({ type: 'profileTop', on: on });
  }
  (function () {
    var st = document.createElement('style');
    st.textContent = 'html.fl-profile nav:has(header h1){display:none!important}html.fl-profile main header{margin-top:' + (11 + (window.__FL_TOP || 0)) + 'px!important}';
    (document.head || document.documentElement).appendChild(st);
  })();

  // Whether they follow you, after the "..." next to their name. It floats there, so nothing on the page moves.
  // "Back" only if you follow them (the page's own button says).
  var follows = {}, followsAsked = {};
  window.__flFollows = function (r) { follows[r.username] = r; followsStep(); };
  function followsStep() {
    if (!S('followsProfile')) return;
    var line = document.getElementById('fl-follows');
    var who = profileOf(), head = who && document.querySelector('main header'), name = head && head.querySelector('h2');
    if (!name || name.textContent.trim().toLowerCase().indexOf(who) !== 0) { if (line) line.remove(); return; }
    if (!followsAsked[who]) { followsAsked[who] = Date.now(); post({ type: 'follows', username: who }); setTimeout(followsStep, 2050); }
    var r = follows[who], words = '', wheel = !r && Date.now() - followsAsked[who] < 2000;
    if (r && typeof r.yes === 'boolean') {
      var mine = r.youFollow;
      [].forEach.call(head.querySelectorAll('button, [role="button"]'), function (b) {
        var t = (b.textContent || '').trim();
        if (/^Following/.test(t)) mine = true; else if (/^Follow( back)?$/i.test(t)) mine = false;
      });
      words = (r.yes ? 'Follows you' : "Doesn't follow you") + (mine ? ' back' : '');
    }
    if (!words && !wheel) { if (line) line.remove(); return; }
    var main = document.querySelector('main');
    if (!line || line.parentNode !== main) {
      if (line) line.remove();
      line = el('div');
      line.id = 'fl-follows';
      line.style.cssText = 'position:absolute;left:0;top:0;width:max-content;font-weight:600;pointer-events:none';
      main.appendChild(line);
    }
    // The "..." is the one with three circles on the name's line.
    var n = name.getBoundingClientRect(), mid = n.top + n.height / 2, after = n.right;
    [].forEach.call(head.querySelectorAll('svg'), function (v) {
      var b = v.getBoundingClientRect();
      if (b.width && Math.abs(b.top + b.height / 2 - mid) < 10 && b.left >= n.right - 1) after = Math.max(after, b.right);
    });
    var want = (words || 'wheel') + Math.round(after) + ',' + Math.round(n.left) + ',' + window.innerWidth;
    if (line.__want !== want) {
      line.__want = want;
      line.textContent = words;
      line.style.color = r && r.yes ? '#29a64d' : '#ff3b30';
      if (!words) {
        var w = el('span');
        w.style.cssText = 'display:block;width:12px;height:12px;box-sizing:border-box;border:2px solid var(--fl-muted);border-top-color:transparent;border-radius:50%';
        w.animate([{ transform: 'rotate(0)' }, { transform: 'rotate(360deg)' }], { duration: 800, iterations: Infinity });
        line.appendChild(w);
      }
      // On one line if there's room, else a little smaller, else on two. After a very long name: under it.
      var room = window.innerWidth - 12 - (after + 8), two = words.replace(/ (you.*)$/, '\n$1');
      line.__under = ![[words, 13, 16], [words, 12, 16], [two, 11, 13]].some(function (o) {
        if (words) line.textContent = o[0];
        line.style.whiteSpace = 'pre'; line.style.fontSize = o[1] + 'px'; line.style.lineHeight = o[2] + 'px';
        return line.getBoundingClientRect().width <= room;
      });
      if (line.__under && words) { line.textContent = words; line.style.fontSize = '12px'; line.style.lineHeight = '14px'; }
    }
    var at = line.getBoundingClientRect();
    var dx = Math.round(line.__under ? n.left - at.left : after + 8 - at.left), dy = Math.round(line.__under ? n.bottom + 3 - at.top : mid - at.height / 2 - at.top);
    if (dx) line.style.left = (parseInt(line.style.left, 10) || 0) + dx + 'px';
    if (dy) line.style.top = (parseInt(line.style.top, 10) || 0) + dy + 'px';
  }

  // A post with a different caption for each photo: Instagram's site shows all of them in a row. The app
  // asks which belongs to which, and only the one of the photo on screen is shown.
  var captions = {}, captionNow = null;
  window.__flCaptions = function (r) { captions[r.code] = r.list; captionStep(); };
  function captionUndo() {
    captionNow.hid.forEach(function (e) { e.style.removeProperty('display'); });
    captionNow.own.remove();
    captionNow = null;
  }
  // Where the caption stands: the box that also has the author's name before it.
  function captionBox(art, first) {
    var w = document.createTreeWalker(art, NodeFilter.SHOW_TEXT), n;
    while (first && (n = w.nextNode())) {
      if (n.textContent.trim().indexOf(first) !== 0) continue;
      for (var e = n.parentElement; e && e !== art; e = e.parentElement) {
        var name = e.querySelector('a[href^="/"]');
        if (!name || !name.textContent.trim() || name.compareDocumentPosition(n) !== Node.DOCUMENT_POSITION_FOLLOWING) continue;
        var kids = [].slice.call(e.children), i = kids.findIndex(function (c) { return c.contains(name); });
        if (i >= 0 && !kids[i].contains(n)) return { box: e, hide: kids.slice(i + 1) };
      }
    }
    return null;
  }
  function captionStep() {
    var mm = /^(?:\/[A-Za-z0-9._]+)?\/p\/([A-Za-z0-9_-]+)\/?$/.exec(location.pathname), code = mm && mm[1];
    if (captionNow && (captionNow.code !== code || !captionNow.own.isConnected)) captionUndo();
    var art = code && document.querySelector('main article');
    if (!art) return;
    var strip = [].filter.call(art.querySelectorAll('div'), function (e) { return e.clientWidth > 200 && e.scrollWidth > e.clientWidth * 1.5; })[0];
    if (!strip) return;
    if (!(code in captions)) { captions[code] = null; post({ type: 'captions', code: code }); return; }
    var list = captions[code];
    if (!list) return;
    if (!captionNow) {
      var f = captionBox(art, (list.filter(Boolean)[0] || '').split('\n')[0].trim().slice(0, 12));
      if (!f) return;
      f.hide.forEach(function (c) { c.style.setProperty('display', 'none', 'important'); });
      var own = document.createElement('span');
      own.className = 'fl-caption';
      own.style.cssText = 'white-space:pre-line;font-size:14px;line-height:18px;overflow-wrap:anywhere';
      f.box.appendChild(own);
      captionNow = { code: code, own: own, hid: f.hide, at: -1 };
    }
    var at = Math.max(0, Math.min(list.length - 1, Math.round(strip.scrollLeft / strip.clientWidth)));
    if (at === captionNow.at) return;
    captionNow.at = at;
    captionNow.own.textContent = '';
    // Names and hashtags stay links.
    (' ' + list[at]).split(/(@[\w.]*\w|#[\p{L}\p{N}_]+)/u).forEach(function (t, i) {
      if (i % 2 === 0) { captionNow.own.appendChild(document.createTextNode(t)); return; }
      var a = document.createElement('a');
      a.href = t[0] === '@' ? '/' + t.slice(1) + '/' : '/explore/tags/' + encodeURIComponent(t.slice(1)) + '/';
      a.textContent = t;
      a.style.color = 'rgb(var(--ig-link))';
      captionNow.own.appendChild(a);
    });
  }
  document.addEventListener('scroll', function (e) { if (captionNow && e.target !== document) captionStep(); }, true);

  // Someone's profile, their "..." menu: Instagram's "Embed" row becomes "Mute account" /
  // "Unmute account" (their posts and stories), checked with Instagram when the menu opens.
  var RESERVED = /^(explore|direct|accounts|p|reel|reels|stories|about|legal|developer|web|challenge|emails|session|notifications|your_activity|create|archive|ads|settings)$/;
  function profileMenuStep() {
    var mm = /^\/([A-Za-z0-9._]+)\/?$/.exec(location.pathname);
    if (!mm || RESERVED.test(mm[1])) return;
    var dialog = document.querySelector('[role="dialog"]');
    if (!dialog || dialog.querySelector('.fl-mute-row')) return;
    var items = [].filter.call(dialog.querySelectorAll('button, [role="button"], [role="menuitem"]'), function (b) { return !b.querySelector('button, [role="button"], [role="menuitem"]'); });
    function item(t) { return items.filter(function (b) { return (b.textContent || '').trim() === t; })[0]; }
    // Instagram took "Embed" away from some menus (January 2027): then it goes above "About this account".
    var embed = item('Embed'), model = embed || item('About this account');
    if (!model || !(embed || item('Report'))) return;
    var username = mm[1].toLowerCase();
    // A copy, without Instagram's own action.
    var row = model.cloneNode(true), label = model.textContent.trim();
    row.classList.add('fl-mute-row');
    if (embed) embed.parentNode.replaceChild(row, embed); else model.parentNode.insertBefore(row, model);
    var leaf = [].filter.call(row.querySelectorAll('*'), function (e) { return e.childElementCount === 0 && e.textContent.trim() === label; })[0] || row;
    makeMuteRow(row, leaf, username);
  }

  // A story's "..." menu (Instagram's viewer, from the row or a profile): "Mute account" /
  // "Unmute account" (their posts and stories), checked with Instagram when the menu opens.
  function storyMenuStep() {
    var sm = /^\/stories\/([A-Za-z0-9._]+)\//.exec(location.pathname);
    if (!sm || sm[1] === 'highlights') return;
    var dialog = [].filter.call(document.querySelectorAll('[role="dialog"]'), function (d) {
      return [].some.call(d.querySelectorAll('button, [role="button"]'), function (b) { return (b.textContent || '').trim() === 'Report'; });
    })[0];
    if (!dialog || dialog.querySelector('.fl-mute-row')) return;
    var buttons = [].slice.call(dialog.querySelectorAll('button, [role="button"]'));
    var cancel = buttons.filter(function (b) { return (b.textContent || '').trim() === 'Cancel'; })[0];
    // Look like the menu's other rows (not the red Report one).
    var model = buttons.filter(function (b) { var t = (b.textContent || '').trim(); return t && t !== 'Report' && t !== 'Cancel'; })[0] || cancel;
    if (!model) return;
    var username = sm[1].toLowerCase();
    var row = model.cloneNode(true);   // a copy: none of Instagram's own action
    row.classList.add('fl-mute-row');
    var leaf = [].filter.call(row.querySelectorAll('*'), function (e) { return e.childElementCount === 0 && e.textContent.trim(); })[0] || row;
    (cancel || model).parentNode.insertBefore(row, cancel || model.nextSibling);
    makeMuteRow(row, leaf, username);
  }
  /* ---------- run ---------- */
  var queued = false, last = 0;
  var STEPS = [homeStep, storyRouteStep, ringStep, routeMarkStep, hideBottomBar, hideAppPrompts, focusSearch, shareStep, shareAppsStep, ownProfileLookStep, feedbackDmStep,
    inboxBackStep, profileTopStep, followsStep, captionStep, profileMenuStep, storyMenuStep, speedButtonStep];
  if (TAB === 'messages') STEPS.push(dmBadgeStep);
  function run() {
    queued = false; last = Date.now();
    if (isAuthPage() && TAB !== 'profile') return;
    // One step failing (Instagram changed something) never stops the others.
    STEPS.forEach(function (f) { try { f(); } catch (e) { post({ type: 'log', text: f.name + ': ' + e }); } });
  }
  function queue() { if (queued) return; queued = true; setTimeout(run, Math.max(120, 300 - (Date.now() - last))); }
  run();
  // The profile's top is set right away, so it isn't seen moving.
  new MutationObserver(function () { try { profileTopStep(); } catch (e) {} queue(); }).observe(document.documentElement, { childList: true, subtree: true });
  window.addEventListener('popstate', queue);
  // Things that change without the page changing (a video starting, a slow menu): now and then.
  setInterval(function () { if (!document.hidden) queue(); }, 2000);
})();
