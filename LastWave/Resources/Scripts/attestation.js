// Runs inside a page on www.youtube.com. Proves to YouTube that a real browser engine asks, then makes tokens.
// The steps follow InnerTubeX (GPL-3.0, see UPSTREAM_NOTICES.md).
window.lastwave = (() => {
  const key = "O43z0dpjhgX20SCx4KAo";
  let mint = null;

  // The page holds the challenge as JSON inside a JavaScript string.
  function challenge(page) {
    const at = page.indexOf("\\x22bgChallenge\\x22");
    const literal = at < 0 ? null : /^'(?:\\[^]|[^'\\])*'/.exec(page.slice(page.lastIndexOf("'", at)));
    if (!literal) throw new Error("no challenge");
    return JSON.parse(new Function("return " + literal[0])()).bgChallenge;
  }

  function load(url) {
    const address = new URL(url, "https://www.google.com");
    if (address.protocol !== "https:" || !["www.google.com", "www.gstatic.com"].includes(address.host)) throw new Error("unexpected script host");
    return new Promise((resolve, reject) => {
      const script = document.createElement("script");
      script.src = address.href;
      script.onload = resolve;
      script.onerror = () => reject(new Error("script failed"));
      document.documentElement.appendChild(script);
    });
  }

  const bytes = text => Uint8Array.from(atob(text.replace(/-/g, "+").replace(/_/g, "/").replace(/\./g, "=")), c => c.charCodeAt(0));

  return {
    // Returns how many seconds the proof lasts.
    async prove(video, visitor) {
      mint = null;
      const answer = await fetch("/watch?app=desktop&v=" + video, { headers: { "X-Goog-Visitor-Id": visitor } });
      const page = await answer.text();
      const task = challenge(page);
      window.yt = { config_: { EVENT_ID: (/"EVENT_ID":"([^"]+)"/.exec(page) || [])[1] } };
      await load(task.interpreterUrl.privateDoNotAccessOrElseTrustedResourceUrlWrappedValue);
      const machine = window[task.globalName];
      if (!machine || !machine.a) throw new Error("no machine");
      const none = () => {};
      const snapshot = await new Promise((resolve, reject) => {
        setTimeout(() => reject(new Error("machine timed out")), 15000);
        Promise.resolve(machine.a(task.program, resolve, true, undefined, none, [[], []], undefined, false, [none, none, none, none, none])).catch(reject);
      });
      const signals = [];
      const proof = await new Promise(resolve => snapshot(resolve, [undefined, undefined, signals, undefined]));
      const reply = await fetch("/api/jnn/v1/GenerateIT", {
        method: "POST",
        headers: { "Content-Type": "application/json+protobuf", "x-goog-api-key": "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw", "x-user-agent": "grpc-web-javascript/0.1" },
        body: JSON.stringify([key, proof]),
      });
      if (!reply.ok) throw new Error("integrity " + reply.status);
      const [integrity, seconds] = await reply.json();
      if (!integrity) throw new Error("not accepted");
      mint = await signals[0](bytes(integrity));
      return seconds;
    },
    async token(identifier) {
      const token = await mint(new TextEncoder().encode(identifier));
      return btoa(String.fromCharCode(...token)).replace(/\+/g, "-").replace(/\//g, "_");
    },
  };
})();
