/*
 * Following: notes which requests Instagram's own page makes (their name, id and yes/no switches),
 * so the app can keep asking the same way when Instagram changes them. Sends nothing anywhere else.
 * Also keeps these pages from telling anyone you viewed their story: the app does that itself, so the
 * eye button's choice holds everywhere.
 */
(function () {
  if (window.__flTeach) return;
  var NAMES = /^(PolarisFeedTimelineRootV2Query|PolarisStoriesV3(ReelPageStandaloneQuery|SeenMutation)|usePolarisLikeMediaXIG(Like|Unlike)Mutation|usePolarisSaveMedia(Save|Unsave)Mutation|usePolarisStoriesV4LikeMutation(Like|Unlike)Mutation|IGDirectStoryShareReplyMutation|PolarisProfilePageContentQuery|PolarisPostRootQuery|usePolaris(Unm|M)ute(Posts|Story)Mutation|usePolarisUnfollowMutation)$/;
  function tell(o) { try { o.type = 'query'; window.webkit.messageHandlers.following.postMessage(o); } catch (e) {} }
  function look(url, body) {
    try {
      if (typeof body !== 'string' || body.indexOf('doc_id=') === -1) return;
      var p = new URLSearchParams(body), n = p.get('fb_api_req_friendly_name') || '';
      if (NAMES.test(n)) tell({ name: n, doc: p.get('doc_id'), url: String(url).replace(/^https:\/\/www\.instagram\.com/, ''), vars: p.get('variables') || '{}' });
    } catch (e) {}
  }
  // True for "seen" on someone else's story (yours and highlights go through).
  function viewOfOthers(body) {
    try {
      if (typeof body !== 'string' || body.indexOf('SeenMutation') === -1) return false;
      var p = new URLSearchParams(body);
      if (!/Stories.*SeenMutation/.test(p.get('fb_api_req_friendly_name') || '')) return false;
      var v = JSON.parse(p.get('variables') || '{}'), me = /(?:^|; )ds_user_id=(\d+)/.exec(document.cookie);
      v = v.reelId || !v.input ? v : v.input;
      return !(/^highlight/.test(String(v.reelId || '')) || (me && String(v.reelMediaOwnerId || '') === me[1]));
    } catch (e) { return true; }
  }
  var f = window.fetch;
  if (f) window.fetch = function (u, i) { look(typeof u === 'string' ? u : (u && u.url) || '', i && i.body); if (viewOfOthers(i && i.body)) { held(); return new Promise(function () {}); } return f.apply(this, arguments); };
  var open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (m, u) { this.__flUrl = u; return open.apply(this, arguments); };
  XMLHttpRequest.prototype.send = function (b) { look(this.__flUrl, b); if (viewOfOthers(b)) { held(); return; } return send.apply(this, arguments); };
  function held() { try { window.webkit.messageHandlers.following.postMessage({ type: 'log', text: 'held back a view from the page' }); } catch (e) {} }
  // The ones this page's code knows without having used them.
  window.__flTeach = function () {
    ['PolarisFeedTimelineRootV2Query', 'PolarisStoriesV3ReelPageStandaloneQuery', 'PolarisStoriesV3SeenMutation', 'usePolarisLikeMediaXIGLikeMutation',
      'usePolarisLikeMediaXIGUnlikeMutation', 'usePolarisStoriesV4LikeMutationLikeMutation', 'usePolarisStoriesV4LikeMutationUnlikeMutation',
      'usePolarisSaveMediaSaveMutation', 'usePolarisSaveMediaUnsaveMutation', 'IGDirectStoryShareReplyMutation', 'PolarisProfilePageContentQuery', 'PolarisPostRootQuery', 'usePolarisMutePostsMutation',
      'usePolarisMuteStoryMutation', 'usePolarisUnmutePostsMutation', 'usePolarisUnmuteStoryMutation', 'usePolarisUnfollowMutation'].forEach(function (n) {
      try {
        var q = window.require(n + '.graphql'), id = q && q.params && q.params.id;
        if (/^\d+$/.test(String(id || ''))) tell({ name: n, doc: String(id), takes: ((q.operation && q.operation.argumentDefinitions) || []).map(function (a) { return a.name; }) });
      } catch (e) {}
    });
  };
})();
