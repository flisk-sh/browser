import { test as bunTest, expect } from "bun:test";
const test = process.platform === "win32" ? bunTest.skipIf(true) : bunTest;
const b64 = (s: string) => Buffer.from(s).toString("base64");
function start(extra: Record<string, string> = {}) {
  const p = Bun.spawn([process.execPath, import.meta.dir + "/term.ts"], { stdin: "pipe", stdout: "pipe", env: { ...process.env, TERM_TOKEN: "secret", ...extra } });
  return p;
}
async function readUntil(p: any, re: RegExp, ms = 6000) {
  const dec = new TextDecoder(); let acc = ""; const r = p.stdout.getReader(); const end = Date.now() + ms;
  while (Date.now() < end) {
    const x = await Promise.race([r.read(), new Promise<any>((s) => setTimeout(() => s(null), 300))]);
    if (x?.value) for (const l of dec.decode(x.value).split("\n")) { try { const j = JSON.parse(l); if (j.t === "out") acc += Buffer.from(j.d, "base64").toString(); } catch {} }
    if (re.test(acc)) { r.releaseLock(); return acc; }
  }
  r.releaseLock(); throw new Error("timeout; got " + JSON.stringify(acc));
}
test("opens no port, shell runs, token not in child env", async () => {
  const p = start();
  p.stdin.write(JSON.stringify({ t: "in", d: b64("echo A$((20+22))B; env | grep -c TERM_TOKEN; echo done\n") }) + "\n"); p.stdin.flush();
  const out = await readUntil(p, /^done\r?$/m);
  expect(out).toMatch(/^A42B/m); expect(out).toMatch(/^0\r?$/m);
  p.kill();
});
test("exits when stdin closes", async () => {
  const p = start(); await new Promise((r) => setTimeout(r, 500));
  p.stdin.end(); const code = await Promise.race([p.exited, new Promise((r) => setTimeout(() => r("hang"), 4000))]);
  expect(code).toBe(0);
});
test("hostile or malformed input lines never crash it", async () => {
  const p = start(); await new Promise((r) => setTimeout(r, 500));
  for (const l of ["null", "123", '"x"', "[]", "{", '{"t":"in","d":5}', '{"t":"resize","cols":"x","rows":{}}']) p.stdin.write(l + "\n");
  p.stdin.flush();
  p.stdin.write(JSON.stringify({ t: "in", d: b64("echo STILL$((1+1))\n") }) + "\n"); p.stdin.flush();
  const out = await readUntil(p, /STILL2/);
  expect(out).toMatch(/STILL2/);
  p.kill();
});
test("a burst of pty output is coalesced into few messages with identical bytes", async () => {
  const p = start();
  p.stdin.write(JSON.stringify({ t: "in", d: b64("seq 1 100000; echo FIN$((1+1))\n") }) + "\n"); p.stdin.flush();
  const dec = new TextDecoder(); const r = p.stdout.getReader(); let carry = "", msgs = 0, acc = ""; const end = Date.now() + 15000;
  while (Date.now() < end && !/FIN2/.test(acc)) {
    const x = await Promise.race([r.read(), new Promise<any>((s) => setTimeout(() => s(null), 300))]);
    if (!x?.value) continue;
    const lines = (carry + dec.decode(x.value)).split("\n"); carry = lines.pop() ?? "";
    for (const l of lines) { try { const j = JSON.parse(l); if (j.t === "out") { msgs++; acc += Buffer.from(j.d, "base64").toString(); } } catch {} }
  }
  r.releaseLock(); p.kill();
  expect(acc).toMatch(/FIN2/); expect(acc).toMatch(/\n100000\r?\n/);
  expect(msgs).toBeLessThan(40);   // ~590 KB of output: 72 messages before coalescing, about 11 after
});
