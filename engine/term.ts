// Terminal backend. No listening port: Swift talks to us over stdin/stdout (NDJSON, base64 payloads).
//   in  (stdin):  {"t":"in","d":"<b64 keystrokes>"}  {"t":"resize","cols":N,"rows":N}
//   out (stdout): {"t":"ready"} {"t":"out","d":"<b64 bytes>"} {"t":"exit","code":N}
// Exits when stdin closes (app quit/crash) or the parent changes, killing the shell's process group.
import { homedir } from "node:os";
import { shellCommand, termEnv, killTreeCommand } from "./platform";

const clamp = (n: unknown, lo: number, hi: number, d: number) => {
  const v = Math.floor(Number(n)); return Number.isFinite(v) ? Math.min(hi, Math.max(lo, v)) : d;
};
const send = (o: object) => { try { process.stdout.write(JSON.stringify(o) + "\n"); } catch { quit(); } };
const plat = process.platform;
const sh = shellCommand(plat, process.env, { pwsh: Boolean(process.env.FLISK_TERM_PWSH) });
const env = termEnv(plat, process.env, homedir(), import.meta.dir + "/vendor/zdot");

let cols = 100, rows = 24, proc: any = null, dead = false;
const ppid0 = process.ppid;

function killShell() {
  if (!proc || dead) return; dead = true;
  const pid = proc.pid as number;
  const tk = killTreeCommand(plat, pid);
  if (tk) { try { (Bun as any).spawn(tk, { stdout: "ignore", stderr: "ignore" }); } catch { try { proc.kill(); } catch {} } return; }
  try { process.kill(-pid, "SIGHUP"); } catch { try { proc.kill("SIGHUP"); } catch {} }
  setTimeout(() => { try { process.kill(-pid, "SIGKILL"); } catch { try { proc.kill("SIGKILL"); } catch {} } }, 1000).unref?.();
}
function quit() {
  const active = Boolean(proc && !dead);
  killShell();
  setTimeout(() => process.exit(0), active ? 1100 : 50);
}

// Coalesce pty reads: a burst of tiny reads becomes one "out" message per 12 ms or 64 KB.
let pend: Buffer[] = [], pendLen = 0, flushTimer: ReturnType<typeof setTimeout> | null = null;
function flushOut() {
  if (flushTimer) { clearTimeout(flushTimer); flushTimer = null; }
  if (!pendLen) return;
  const all = Buffer.concat(pend, pendLen); pend = []; pendLen = 0;
  send({ t: "out", d: all.toString("base64") });
}
function out(bytes: Uint8Array) {
  pend.push(Buffer.from(bytes)); pendLen += bytes.length;
  if (pendLen >= 65536) flushOut();
  else if (!flushTimer) flushTimer = setTimeout(flushOut, 12);
}
function spawn() {
  dead = false;
  const opts: any = { cwd: homedir(), env };
  if (sh.pty) opts.terminal = { cols, rows, data(_t: unknown, bytes: Uint8Array) { out(bytes); } };
  proc = (Bun as any).spawn(sh.cmd, sh.pty ? opts : { ...opts, stdin: "pipe", stdout: "pipe", stderr: "pipe" });
  if (sh.pty && !proc.terminal) {
    // no pty in this Bun: fall back to piped stdio, same NDJSON protocol
    try { proc.kill(); } catch {}
    sh.pty = false;
    proc = (Bun as any).spawn(sh.cmd, { cwd: homedir(), env, stdin: "pipe", stdout: "pipe", stderr: "pipe" });
  }
  if (!sh.pty) {
    for (const s of [proc.stdout, proc.stderr]) void (async () => { try { for await (const c of s) out(c); } catch {} })();
  }
  const mine = proc;
  proc.exited.then((code: number) => { if (mine === proc) { dead = true; flushOut(); send({ t: "exit", code }); } });
}
function writeIn(b: Buffer) {
  if (proc?.terminal) proc.terminal.write(b);
  else { try { proc?.stdin?.write(b); proc?.stdin?.flush?.(); } catch {} }
}

function handle(line: string) {
  let m: any; try { m = JSON.parse(line); } catch { return; }
  if (!m || typeof m !== "object") return;   // "null", numbers, strings: ignore (null.t used to crash the process)
  if (m.t === "in" && typeof m.d === "string" && m.d.length < 262144) {
    if (dead) { spawn(); return; }           // any key after exit restarts the shell
    writeIn(Buffer.from(m.d, "base64"));
  } else if (m.t === "resize") {
    cols = clamp(m.cols, 10, 500, cols); rows = clamp(m.rows, 3, 200, rows);
    try { proc?.terminal?.resize(cols, rows); } catch {}
  }
}

let buf = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", (s: string) => {
  buf += s;
  if (buf.length > 1 << 20) buf = "";
  let i: number; while ((i = buf.indexOf("\n")) >= 0) { const l = buf.slice(0, i); buf = buf.slice(i + 1); if (l) handle(l); }
});
process.stdout.on("error", () => quit());
process.stdin.on("end", quit); process.stdin.on("close", quit);
process.on("SIGTERM", quit); process.on("SIGINT", quit);
setInterval(() => { if (process.ppid !== ppid0) quit(); }, 2000);

spawn(); send({ t: "ready" });
