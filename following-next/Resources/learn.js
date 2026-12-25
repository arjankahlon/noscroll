/*
 * Following: notes which requests Instagram's own page makes (their name, id and yes/no switches),
 * so the app can keep asking the same way when Instagram changes them. Sends nothing anywhere else.
 */
(function () {
  if (window.__flTeach) return;
  var NAMES = /^(PolarisFeedTimelineRootV2Query|PolarisStoriesV3(ReelPageStandaloneQuery|SeenMutation)|usePolarisLikeMediaXIG(Like|Unlike)Mutation|usePolarisSaveMedia(Save|Unsave)Mutation|usePolarisStoriesV4LikeMutation(Like|Unlike)Mutation|IGDirectStoryShareReplyMutation|PolarisProfilePageContentQuery)$/;
  function tell(o) { try { o.type = 'query'; window.webkit.messageHandlers.following.postMessage(o); } catch (e) {} }
  function look(url, body) {
    try {
      if (typeof body !== 'string' || body.indexOf('doc_id=') === -1) return;
      var p = new URLSearchParams(body), n = p.get('fb_api_req_friendly_name') || '';
      if (NAMES.test(n)) tell({ name: n, doc: p.get('doc_id'), url: String(url).replace(/^https:\/\/www\.instagram\.com/, ''), vars: p.get('variables') || '{}' });
    } catch (e) {}
  }
  var f = window.fetch;
  if (f) window.fetch = function (u, i) { look(typeof u === 'string' ? u : (u && u.url) || '', i && i.body); return f.apply(this, arguments); };
  var open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (m, u) { this.__flUrl = u; return open.apply(this, arguments); };
  XMLHttpRequest.prototype.send = function (b) { look(this.__flUrl, b); return send.apply(this, arguments); };
  // The ones this page's code knows without having used them.
  window.__flTeach = function () {
    ['PolarisFeedTimelineRootV2Query', 'PolarisStoriesV3ReelPageStandaloneQuery', 'PolarisStoriesV3SeenMutation', 'usePolarisLikeMediaXIGLikeMutation',
      'usePolarisLikeMediaXIGUnlikeMutation', 'usePolarisStoriesV4LikeMutationLikeMutation', 'usePolarisStoriesV4LikeMutationUnlikeMutation',
      'usePolarisSaveMediaSaveMutation', 'usePolarisSaveMediaUnsaveMutation', 'IGDirectStoryShareReplyMutation', 'PolarisProfilePageContentQuery'].forEach(function (n) {
      try {
        var q = window.require(n + '.graphql'), id = q && q.params && q.params.id;
        if (/^\d+$/.test(String(id || ''))) tell({ name: n, doc: String(id), takes: ((q.operation && q.operation.argumentDefinitions) || []).map(function (a) { return a.name; }) });
      } catch (e) {}
    });
  };
})();
