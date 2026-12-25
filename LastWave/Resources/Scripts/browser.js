// The little of a browser that YouTube's player script touches while it loads. Everything answers, nothing happens.
var window = this, self = this, globalThis = this;
var nothing = new Proxy(function () { return nothing; }, {
  get: function (target, key) {
    if (key === Symbol.toPrimitive) return function () { return ""; };
    if (key === Symbol.iterator) return function () { return { next: function () { return { done: true }; } }; };
    return key === "length" ? 0 : nothing;
  },
  set: function () { return true; },
  has: function () { return true; },
  construct: function () { return nothing; }
});
var location = { href: "https://www.youtube.com/", origin: "https://www.youtube.com", protocol: "https:", hostname: "www.youtube.com", pathname: "/", search: "", hash: "" };
var navigator = { userAgent: "Mozilla/5.0", language: "en", platform: "", vendor: "", mediaDevices: nothing, connection: nothing };
var performance = { now: function () { return Date.now(); }, timing: {}, mark: nothing, measure: nothing };
var document = nothing, localStorage = nothing, sessionStorage = nothing, XMLHttpRequest = nothing;
var setTimeout = function () { return 0; }, setInterval = setTimeout, clearTimeout = setTimeout, clearInterval = setTimeout;
var requestAnimationFrame = setTimeout, addEventListener = nothing, removeEventListener = nothing;
var _yt_player = {};
