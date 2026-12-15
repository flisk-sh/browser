import { test as bunTest, expect } from "bun:test";
const test = process.platform === "win32" ? bunTest.skipIf(true) : bunTest;
const b64 = (s: string) => Buffer.from(s).toString("base64");
async function within<T>(result: Promise<T>, failure: string): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([result, new Promise<never>((_, reject) => {
      timer = setTimeout(() => reject(new Error(failure)), 4000);
    })]);
  } finally {
    clearTimeout(timer);
  }
}
async function start() {
  const p = Bun.spawn([process.execPath, import.meta.dir + "/term.ts"], { stdin: "pipe", stdout: "pipe", env: { ...process.env, TERM_TOKEN: "secret" } });
  const reader = p.stdout.pipeThrough(new TextDecoderStream()).getReader();
  let pending = "";
  let output = "";
  async function readUntil(match: (type: string) => boolean) {
    for (;;) {
      const newline = pending.indexOf("\n");
      if (newline === -1) {
        const { value, done } = await reader.read();
        if (done) throw new Error("terminal exited before expected output: " + JSON.stringify(output));
        pending += value;
        continue;
      }
      const message = JSON.parse(pending.slice(0, newline));
      pending = pending.slice(newline + 1);
      if (message.t === "out") output += Buffer.from(message.d, "base64").toString();
      if (match(message.t)) return output;
    }
  }
  try {
    await within(readUntil(type => type === "ready"), "terminal did not become ready");
    return { p, readOutput: (re: RegExp) => within(readUntil(() => re.test(output)), "terminal did not produce expected output") };
  } catch (error) {
    p.kill();
    throw error;
  }
}
test("opens no port, shell runs, token not in child env", async () => {
  const { p, readOutput } = await start();
  try {
    p.stdin.write(JSON.stringify({ t: "in", d: b64("echo A$((20+22))B; env | grep -c TERM_TOKEN; echo done\n") }) + "\n"); p.stdin.flush();
    const out = await readOutput(/^done\r?$/m);
    expect(out).toMatch(/^A42B/m); expect(out).toMatch(/^0\r?$/m);
  } finally {
    p.kill();
  }
});
test("exits when stdin closes", async () => {
  const { p } = await start();
  try {
    p.stdin.end();
    expect(await within(p.exited, "terminal stayed alive after stdin closed")).toBe(0);
  } finally {
    p.kill();
  }
});
test("hostile or malformed input lines never crash it", async () => {
  const { p, readOutput } = await start();
  try {
    for (const l of ["null", "123", '"x"', "[]", "{", '{"t":"in","d":5}', '{"t":"resize","cols":"x","rows":{}}']) p.stdin.write(l + "\n");
    p.stdin.flush();
    p.stdin.write(JSON.stringify({ t: "in", d: b64("echo STILL$((1+1))\n") }) + "\n"); p.stdin.flush();
    expect(await readOutput(/STILL2/)).toMatch(/STILL2/);
  } finally {
    p.kill();
  }
});
