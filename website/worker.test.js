import { expect, test } from "bun:test";
import worker from "./worker.js";

const env = { ASSETS: { fetch: async () => new Response("the page") } };

test("http goes to https", async () => {
  const response = await worker.fetch(new Request("http://browser.flisk.si/?a=1"), env);
  expect(response.status).toBe(301);
  expect(response.headers.get("location")).toBe("https://browser.flisk.si/?a=1");
});

test("https gets the file", async () => {
  const response = await worker.fetch(new Request("https://browser.flisk.si/"), env);
  expect(response.status).toBe(200);
  expect(await response.text()).toBe("the page");
});
