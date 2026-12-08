// Terminal page. Talks to the app only through the "term" script message handler (no sockets).
(function () {
  var post = function (m) { window.webkit.messageHandlers.term.postMessage(m); };
  var term = new Terminal({
    fontFamily: 'Menlo, Monaco, "SF Mono", monospace', fontSize: 12.5, cursorBlink: true, scrollback: 5000,
    allowProposedApi: false,
    theme: { background: "#141414", foreground: "#F2F2F2", cursor: "#F2F2F2", selectionBackground: "#4C4C4C" },
    linkHandler: { activate: function (_e, uri) { post({ t: "open", url: uri }); } }
  });
  var fit = new FitAddon.FitAddon();
  term.loadAddon(fit);
  term.open(document.getElementById("t"));
  var b64 = function (u8) { var s = ""; for (var i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]); return btoa(s); };
  var enc = new TextEncoder();
  term.onData(function (d) { post({ t: "in", d: b64(enc.encode(d)) }); });
  term.onBinary(function (d) { var a = new Uint8Array(d.length); for (var i = 0; i < d.length; i++) a[i] = d.charCodeAt(i) & 255; post({ t: "in", d: b64(a) }); });
  var last = "";
  function refit() { try { fit.fit(); } catch (e) {} var k = term.cols + "x" + term.rows; if (k !== last) { last = k; post({ t: "resize", cols: term.cols, rows: term.rows }); } }
  new ResizeObserver(refit).observe(document.body);
  window.__term = {
    paste: function (s) { term.paste(s); },
    out: function (b) { var s = atob(b), a = new Uint8Array(s.length); for (var i = 0; i < s.length; i++) a[i] = s.charCodeAt(i); term.write(a); },
    exit: function (c) { term.write("\r\n\x1b[2m[shell exited " + c + " - press any key to restart]\x1b[0m\r\n"); },
    sel: function () { return term.getSelection(); },
    focus: function () { term.focus(); },
    refit: refit
  };
  refit(); post({ t: "ready" });
})();
