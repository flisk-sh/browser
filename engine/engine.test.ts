import { test, expect } from "bun:test";
// The engine fetches any URL it is given, so only the app may talk to it: no foreign Host (DNS rebinding),
// no Origin / cross-site fetch (a web page aiming at 127.0.0.1), and it must quit when its parent dies.
const port = 17000 + Math.floor(Math.random() * 2000);
async function up(env: Record<string, string> = {}) {
  const p = Bun.spawn([process.execPath, import.meta.dir + "/engine.ts"], { stdout: "ignore", stderr: "ignore", env: { ...process.env, PORT: String(port), ...env } });
  for (let i = 0; i < 50; i++) { try { await fetch(`http://127.0.0.1:${port}/`); return p; } catch { await new Promise((r) => setTimeout(r, 100)); } }
  throw new Error("engine did not start");
}
test("engine refuses foreign Host, Origin and cross-site requests but serves the app", async () => {
  const p = await up();
  const u = `http://127.0.0.1:${port}/?url=ftp://x`;   // non-http(s): answers 400 without any network access
  expect((await fetch(u)).status).toBe(400);                                                       // allowed through to validation
  const root = await fetch(`http://127.0.0.1:${port}/`);                             // a first visit to the root explains itself
  expect(root.status).toBe(400);
  expect(await root.text()).toContain("This is the browser reader");
  const refused = await fetch(u, { headers: { host: "evil.example" } });
  expect(refused.status).toBe(403);
  expect(await refused.text()).toContain("only answers the browser app");
  expect((await fetch(u, { headers: { origin: "https://evil.example" } })).status).toBe(403);
  expect((await fetch(u, { headers: { "sec-fetch-site": "cross-site" } })).status).toBe(403);
  expect((await fetch(u, { headers: { "sec-fetch-site": "none" } })).status).toBe(400);
  p.kill();
});
test("a bad or non-http address gets a readable page that says what to type", async () => {
  const p = await up();
  const bad = await fetch(`http://127.0.0.1:${port}/?url=notaurl`);
  const bt = await bad.text();
  expect(bad.status).toBe(400);
  expect(bad.headers.get("content-type")).toBe("text/html; charset=utf-8");
  expect(bt).toContain("Cannot open page");
  expect(bt).toContain("https://example.com");
  expect(bt).not.toBe("bad url");
  const ftp = await (await fetch(`http://127.0.0.1:${port}/?url=ftp://x`)).text();
  expect(ftp).toContain("only opens http:// and https://");
  expect(ftp).not.toBe("http(s) only");
  p.kill();
});
test("with EXIT_WITH_PARENT=1 it quits when its parent is killed", async () => {
  const base = `${require("os").tmpdir()}/engine-test-${process.pid}-${Date.now()}-${Math.random().toString(36).slice(2)}`;
  const pidFile = `${base}.pid`;
  const errFile = `${base}.err`;
  const entry = `${import.meta.dir}/engine.ts`;
  const url = `http://127.0.0.1:${port + 1}/`;
  const sh = Bun.spawn([
    "sh",
    "-c",
    `EXIT_WITH_PARENT=1 PORT="$4" "$0" "$1" >/dev/null 2>"$2" & echo $! > "$3"; wait`,
    process.execPath,
    entry,
    errFile,
    pidFile,
    String(port + 1),
  ], { stdout: "ignore", stderr: "ignore" });
  let pid = 0;
  const alive = () => {
    if (!pid) return false;
    try { process.kill(pid, 0); return true; } catch { return false; }
  };
  const readPid = async () => {
    try {
      const raw = (await Bun.file(pidFile).text()).trim();
      const n = Number(raw);
      return Number.isInteger(n) && n > 0 ? n : 0;
    } catch {
      return 0;
    }
  };
  const startupError = async (why: string, lastHttp: string) => {
    const stderr = (await Bun.file(errFile).text().catch(() => "")).trim();
    return new Error(
      `engine failed to start (${entry}, child ${pid || "unknown"} ${why}${lastHttp ? `; last HTTP: ${lastHttp}` : ""}): ${stderr || "no stderr"}`,
    );
  };
  try {
    const readyBy = Date.now() + 6000;
    let ready = false;
    let lastHttp = "no response";
    while (Date.now() < readyBy) {
      if (!pid) pid = await readPid();
      if (!pid) {
        await Bun.sleep(100);
        continue;
      }
      if (!alive()) throw await startupError("exited before becoming ready", lastHttp);
      try {
        const res = await fetch(url, { signal: AbortSignal.timeout(500) });
        const body = await res.text();
        lastHttp = `HTTP ${res.status} ${JSON.stringify(body.slice(0, 120))}`;
        if (res.status === 400 && body.includes("This is the browser reader") && alive()) {
          ready = true;
          break;
        }
      } catch (error) {
        lastHttp = error instanceof Error ? error.message : String(error);
      }
      await Bun.sleep(100);
    }
    if (!ready) {
      throw await startupError(
        pid ? `never served GET / as HTTP 400 with "This is the browser reader"` : "pid file was not written",
        lastHttp,
      );
    }
    expect(alive()).toBe(true);
    sh.kill("SIGKILL");
    const exitedBy = Date.now() + 8000;
    while (Date.now() < exitedBy && alive()) await Bun.sleep(200);
    const survived = alive();
    if (survived) {
      try { process.kill(pid, "SIGKILL"); } catch {}
      throw new Error(`engine child ${pid} stayed alive after its parent was SIGKILLed`);
    }
  } finally {
    if (alive()) { try { process.kill(pid, "SIGKILL"); } catch {} }
    try { sh.kill("SIGKILL"); } catch {}
    try { require("fs").rmSync(pidFile, { force: true }); } catch {}
    try { require("fs").rmSync(errFile, { force: true }); } catch {}
  }
}, 20000);
test("error page escapes quotes in the URL and every response carries CSP and nosniff", async () => {
  const p = await up();
  const q = `http://127.0.0.1:${port}/`;
  for (const u of [q, q + "?url=ftp://x", q + "?url=" + encodeURIComponent('http://a"onmouseover="alert(1)/x')]) {
    const r = await fetch(u); const t = await r.text();
    expect(r.headers.get("content-security-policy")).toBe("default-src 'none'; img-src * data:; style-src 'unsafe-inline'");
    expect(r.headers.get("x-content-type-options")).toBe("nosniff");
    expect(t).not.toContain('"onmouseover="');
  }
  const t = await (await fetch(q + "?url=" + encodeURIComponent('http://a"onmouseover="alert(1)/x'))).text();
  expect(t).toContain("&quot;onmouseover=");
  p.kill();
});
test("a page body over the 5 MB cap fails with a clear error instead of a silently cut page", async () => {
  // A local origin serving a 6 MB HTML body; the engine must refuse it, not serve a truncated page.
  const origin = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: () => new Response("<!doctype html><p>" + "A".repeat(6 * 1024 * 1024) + "</p>", { headers: { "content-type": "text/html" } }) });
  const p = await up();
  try {
    const r = await fetch(`http://127.0.0.1:${port}/?url=${encodeURIComponent(`http://127.0.0.1:${origin.port}/huge`)}`);
    const t = await r.text();
    expect(r.status).toBe(413);
    expect(r.headers.get("x-engine-fallback")).toBe("error");
    expect(t).toContain("larger than 5 MB");
    expect(t).not.toContain("AAAAAAAAAA");
  } finally { p.kill(); origin.stop(true); }
});

test("a redirect loop fails with a plain message, not the runtime's TooManyRedirects text", async () => {
  // The engine follows redirects itself (max 5 hops) so a loop ends in one readable error page, not Bun's "pass verbose: true" text.
  const origin = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: req => new URL(req.url).pathname === "/loop" ? new Response(null, { status: 302, headers: { location: "/loop" } }) : new Response("nope", { status: 404 }) });
  const p = await up();
  try {
    const r = await fetch(`http://127.0.0.1:${port}/?url=${encodeURIComponent(`http://127.0.0.1:${origin.port}/loop`)}`);
    const t = await r.text();
    expect(r.status).toBe(508);
    expect(r.headers.get("x-engine-fallback")).toBe("error");
    expect(t).toContain("This page redirected too many times, so it was not read");
    expect(t).not.toContain("verbose");
    expect(t).not.toContain("TooManyRedirects");
  } finally { p.kill(); origin.stop(true); }
});
test("a chain of 3 redirects still reads the final page", async () => {
  const origin = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: req => {
    const p = new URL(req.url).pathname;
    const hop = /^\/hop(\d)$/.exec(p);
    if (hop) return new Response(null, { status: 302, headers: { location: hop[1] === "3" ? "/final" : `/hop${+hop[1] + 1}` } });
    return new Response("<p>" + "word ".repeat(200) + "</p>", { headers: { "content-type": "text/html" } });
  } });
  const p = await up();
  try {
    const r = await fetch(`http://127.0.0.1:${port}/?url=${encodeURIComponent(`http://127.0.0.1:${origin.port}/hop1`)}`);
    expect(r.status).toBe(200);
    expect(await r.text()).toContain("word word");
  } finally { p.kill(); origin.stop(true); }
});
test("a hung upstream still gets a 502 page instead of an empty reply", async () => {
  // Origin accepts the connection but never sends headers: the reader's 15 s
  // upstream budget must outlive Bun.serve's idle timeout, or the client gets
  // an empty reply and the "Cannot open page" page goes to a dead socket.
  const origin = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: () => new Promise(() => {}) });
  const p = await up();
  try {
    const t0 = performance.now();
    const r = await fetch(`http://127.0.0.1:${port}/?url=${encodeURIComponent(`http://127.0.0.1:${origin.port}/`)}`);
    const t = await r.text();
    expect(r.status).toBe(502);
    expect(r.headers.get("x-engine-fallback")).toBe("error");
    expect(t).toContain("Cannot open page");
    expect(performance.now() - t0).toBeLessThan(16000);
  } finally { p.kill(); origin.stop(true); }
}, 20000);
