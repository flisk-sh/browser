import { test, expect } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
// The engine fetches any URL it is given, so only the app may talk to it: no foreign Host (DNS rebinding),
// no Origin / cross-site fetch (a web page aiming at 127.0.0.1), and it must quit when its parent dies.
const port = 17000 + Math.floor(Math.random() * 2000);
const engine = join(import.meta.dir, "engine.ts");
async function waitFor(check: () => boolean | Promise<boolean>, failure: string) {
  const deadline = performance.now() + 4000;
  do {
    if (await check()) return;
    await Bun.sleep(20);
  } while (performance.now() < deadline);
  throw new Error(failure);
}
async function listening(port: number) {
  try {
    const response = await fetch(`http://127.0.0.1:${port}/`, { signal: AbortSignal.timeout(200) });
    await response.text();
    return response.status === 400;
  } catch {
    return false;
  }
}
async function up(env: Record<string, string> = {}) {
  const p = Bun.spawn([process.execPath, engine], { stdout: "ignore", stderr: "ignore", env: { ...process.env, PORT: String(port), ...env } });
  try {
    await waitFor(() => {
      if (p.exitCode !== null) throw new Error(`engine exited before listening (code ${p.exitCode})`);
      return listening(port);
    }, "engine did not start");
    return p;
  } catch (error) {
    p.kill();
    throw error;
  }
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
  const dir = mkdtempSync(join(tmpdir(), "browser-engine-"));
  const pidPath = join(dir, "child.pid");
  const childPort = port + 1;
  let sh: ReturnType<typeof Bun.spawn> | undefined;
  // A new Bun.file each time: one that was asked before the file existed keeps reading it as empty (Bun 1.4.5).
  const childPid = async () => {
    const pidFile = Bun.file(pidPath);
    return await pidFile.exists() ? Number((await pidFile.text()).trim()) : 0;
  };
  const alive = (pid: number) => { try { process.kill(pid, 0); return true; } catch { return false; } };
  try {
    const parentSrc = `const c = Bun.spawn([process.execPath, ${JSON.stringify(engine)}], { env: process.env, stdout: "ignore", stderr: "ignore" }); require("fs").writeFileSync(${JSON.stringify(pidPath)}, String(c.pid)); setInterval(() => {}, 1000);`;
    sh = Bun.spawn([process.execPath, "-e", parentSrc], {
      stdout: "ignore", stderr: "ignore",
      env: { ...process.env, EXIT_WITH_PARENT: "1", BROWSER_PARENT_POLL_MS: "20", PORT: String(childPort) },
    });
    const parent = sh;
    await waitFor(async () => {
      if (parent.exitCode !== null) throw new Error("engine parent exited before startup");
      return (await childPid()) > 0 && await listening(childPort);
    }, "child engine did not start");
    const pid = await childPid();
    expect(alive(pid)).toBe(true);
    sh.kill("SIGKILL");
    await waitFor(() => !alive(pid), "child engine stayed alive after its parent exited");
    expect(alive(pid)).toBe(false);
  } finally {
    sh?.kill("SIGKILL");
    await sh?.exited;
    const pid = await childPid();
    if (pid > 0 && alive(pid)) {
      try { process.kill(pid, "SIGKILL"); } catch {}
    }
    rmSync(dir, { recursive: true, force: true });
  }
});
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

test("cancelling a reader request stops receiving the upstream HTML", async () => {
  const p = await up();
  const { promise: started, resolve: start } = Promise.withResolvers<void>();
  const { promise: cancelled, resolve: cancel } = Promise.withResolvers<void>();
  let finish: ReturnType<typeof setTimeout> | undefined;
  const origin = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    fetch: () => new Response(new ReadableStream({
      start(controller) {
        const encoder = new TextEncoder();
        controller.enqueue(encoder.encode("<p>Local fixture"));
        finish = setTimeout(() => {
          controller.enqueue(encoder.encode("</p>"));
          controller.close();
        }, 2000);
        start();
      },
      cancel() { clearTimeout(finish); cancel(); },
    }), { headers: { "content-type": "text/html" } }),
  });
  const client = new AbortController();
  let timeout: ReturnType<typeof setTimeout> | undefined;
  try {
    const url = new URL(`http://127.0.0.1:${port}/`);
    url.searchParams.set("url", origin.url.href);
    const response = fetch(url, { signal: client.signal });
    await Promise.race([started, response]);
    client.abort();
    await expect(response).rejects.toMatchObject({ name: "AbortError" });
    await Promise.race([
      cancelled,
      new Promise<never>((_, reject) => {
        timeout = setTimeout(() => reject(new Error("upstream HTML was still open after 1 s")), 1000);
      }),
    ]);
  } finally {
    client.abort();
    clearTimeout(timeout);
    clearTimeout(finish);
    p.kill();
    origin.stop(true);
  }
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
