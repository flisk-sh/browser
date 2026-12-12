import { expect, test } from "bun:test"
import { join } from "path"
import { version } from "../package.json"

async function exchange(...lines: string[]) {
  const child = Bun.spawn([process.execPath, join(import.meta.dir, "mcp.ts")], {
    stdin: new Blob([lines.join("\n") + "\n"]),
    stdout: "pipe",
    stderr: "pipe",
    env: { ...process.env, BROWSER_CONTROL_SOCK: join(import.meta.dir, "none.sock") },
  })
  const [code, stdout, stderr] = await Promise.all([child.exited, new Response(child.stdout).text(), new Response(child.stderr).text()])

  expect(code).toBe(0)
  expect(stderr).toBe("")
  return stdout.trim().split("\n").filter(Boolean).map(line => JSON.parse(line))
}

test("initialize reports the package version", async () => {
  const [reply] = await exchange(JSON.stringify({ jsonrpc: "2.0", id: 1, method: "initialize" }))
  expect(reply).toMatchObject({ id: 1, result: { serverInfo: { version } } })
})

test.each([
  ["{not json", -32700],
  ['[{"jsonrpc":"2.0","id":8,"method":"ping"}]', -32600],
  ["null", -32600],
] as const)("rejects %s and still answers the next request", async (line, code) => {
  const replies = await exchange(line, '{"jsonrpc":"2.0","method":"notifications/initialized"}', '{"jsonrpc":"2.0","id":9,"method":"ping"}')
  expect(replies).toHaveLength(2)
  expect(replies[0]).toMatchObject({ jsonrpc: "2.0", id: null, error: { code } })
  expect(replies[1]).toEqual({ jsonrpc: "2.0", id: 9, result: {} })
})

test.each([
  [undefined, /params.*name/i],
  [{ name: 42 }, /name.*string/i],
  [{ name: "nope" }, /unknown tool.*nope/i],
  [{ name: "fetch_page", arguments: null }, /arguments.*object/i],
  [{ name: "fetch_page", arguments: { url: 123 } }, /url must be a string/i],
  [{ name: "fetch_page", arguments: { url: "bad", js: "yes" } }, /js.*auto.*true.*false.*yes/i],
  [{ name: "fetch_page", arguments: { url: "bad", bogus: 1 } }, /unknown argument.*bogus/i],
  [{ name: "fetch_page", arguments: { url: "bad", constructor: 1 } }, /unknown argument.*constructor/i],
  [{ name: "wait_for", arguments: { timeout_ms: "slow" } }, /timeout_ms.*number/i],
  [{ name: "fill_form", arguments: { fields: [] } }, /fields.*object/i],
  [{ name: "fill_form", arguments: { fields: {}, submit: 42 } }, /submit.*boolean.*string/i],
  [{ name: "run_steps", arguments: { steps: {} } }, /steps.*array/i],
] as const)("tools/call rejects invalid params %j", async (params, message) => {
  const [reply] = await exchange(JSON.stringify({ jsonrpc: "2.0", id: "call", method: "tools/call", params }))
  expect(reply).toMatchObject({ jsonrpc: "2.0", id: "call", error: { code: -32602 } })
  expect(reply.error.message).toMatch(message)
  expect(reply.result).toBeUndefined()
})

test("a valid text selector reaches the tool and reports Agent Control being off", async () => {
  const params = { name: "query_selector", arguments: { text: "Learn" } }
  const [reply] = await exchange(JSON.stringify({ jsonrpc: "2.0", id: 0, method: "tools/call", params }))
  expect(reply.result.isError).toBe(true)
  expect(reply.result.content[0].text).toContain("Agent Control is off")
})

test("tools/list advertises the accepted arguments", async () => {
  const [reply] = await exchange('{"jsonrpc":"2.0","id":1,"method":"tools/list"}')
  for (const tool of reply.result.tools) {
    expect(tool.inputSchema.additionalProperties).toBe(false)
    if (tool.name === "query_selector" || tool.name === "click") expect(tool.inputSchema.properties.text.type).toBe("string")
  }
})
