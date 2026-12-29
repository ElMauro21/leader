import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { after, test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { startEngine } from "../src/server.ts";
import type { Tmux } from "../src/tmux.ts";
import { copyDemo, emptyHome, planOf, writePlanText } from "./helpers.ts";

const root = copyDemo();
const home = emptyHome();
const typed: string[] = [];
const tmux: Tmux = {
  sessions: () => new Map([["hq-demo-nana", 30]]),
  type: (session, text) => typed.push(`${session} < ${text}`) > 0,
  enter: () => true,
};
const server = await startEngine({ root, home, port: 0, tmux, deliverEveryMs: 20, submitWaitMs: 5, pullRequests: null });
const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
const url = `${base}/mcp`;
const token = readFileSync(join(home, "agent-token"), "utf8").trim();
after(() => server.close());

function post(body: unknown, agent = "mauro", secret = token): Promise<Response> {
  return fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${secret}`, "X-HQ-Agent": agent },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

function hook(agent: string, event: string, body: unknown = {}, secret = token): Promise<Response> {
  return fetch(`${base}/hook/${agent}/${event}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${secret}` },
    body: JSON.stringify(body),
  });
}

function say(agent: string, to: string, text: string): Promise<any> {
  return ask("tools/call", { name: "send_message", arguments: { to, text } }, agent);
}

async function ask(method: string, params: unknown, agent = "mauro"): Promise<any> {
  const response = await post({ jsonrpc: "2.0", id: 7, method, params }, agent);
  assert.equal(response.status, 200);
  assert.match(response.headers.get("content-type") ?? "", /application\/json/);
  const reply = await response.json();
  assert.deepEqual({ jsonrpc: reply.jsonrpc, id: reply.id }, { jsonrpc: "2.0", id: 7 });
  return reply;
}

test("the token is made once and only its owner can read it", () => {
  assert.match(token, /^[0-9a-f]{48}$/);
  assert.equal(statSync(join(home, "agent-token")).mode & 0o777, 0o600);
});

test("nobody gets in without the token or a name from the team", async () => {
  const hello = { jsonrpc: "2.0", id: 1, method: "tools/list" };
  assert.equal((await post(hello, "mauro", "wrong")).status, 401);
  assert.equal((await post(hello, "pedro")).status, 401);
  assert.equal((await fetch(url, { method: "POST", body: "{}" })).status, 401);
});

test("it greets a client with the version the client speaks", async () => {
  const params = { protocolVersion: "2025-03-26", capabilities: {}, clientInfo: { name: "test", version: "1" } };
  const { result } = await ask("initialize", params);
  assert.equal(result.protocolVersion, "2025-03-26");
  assert.deepEqual(result.capabilities, { tools: {} });
  assert.equal(result.serverInfo.name, "leader");
  const unknown = await ask("initialize", { ...params, protocolVersion: "1999-01-01" });
  assert.equal(unknown.result.protocolVersion, "2025-06-18");
});

test("a notice gets no answer", async () => {
  const response = await post({ jsonrpc: "2.0", method: "notifications/initialized" });
  assert.equal(response.status, 202);
  assert.equal(await response.text(), "");
});

test("each agent is offered its own tools, with what they take", async () => {
  const lead = (await ask("tools/list", {})).result.tools;
  const nana = (await ask("tools/list", {}, "nana")).result.tools;
  assert.ok(lead.some((tool: any) => tool.name === "assign_task"));
  assert.ok(!nana.some((tool: any) => tool.name === "assign_task"));
  const create = lead.find((tool: any) => tool.name === "create_task");
  assert.deepEqual(create.inputSchema.required, ["title"]);
  assert.deepEqual(create.inputSchema.properties.files, {
    type: "array",
    items: { type: "string" },
    description: "The only files or folders this task may edit",
  });
  assert.equal(create.inputSchema.additionalProperties, false);
  assert.deepEqual(lead.find((tool: any) => tool.name === "list_workers").inputSchema, {
    type: "object",
    properties: {},
    additionalProperties: false,
  });
});

test("a call changes the plan file and leaves no half-written one", async () => {
  const { result } = await ask("tools/call", { name: "create_task", arguments: { title: "feat: over http", boardId: "NXT" } });
  assert.equal(result.isError, undefined);
  assert.equal(JSON.parse(result.content[0].text).id, "NXT-T01");
  assert.equal(planOf(root).tasks.at(-1)?.title, "feat: over http");
  assert.deepEqual(readdirSync(join(root, ".jsmhq")).sort(), ["config.json", "plan.json"]);
  assert.ok(readFileSync(join(root, ".jsmhq/plan.json"), "utf8").endsWith("}\n"));
});

test("a refused call is an answer, not a failure of the server", async () => {
  const { result } = await ask("tools/call", { name: "create_board", arguments: { title: "Mine" } }, "nana");
  assert.equal(result.isError, true);
  assert.deepEqual(result.content, [{ type: "text", text: "Only the lead can do this. Ask the lead with send_message." }]);
});

test("the server tells running agents from the rest", async () => {
  const { result } = await ask("tools/call", { name: "list_workers" });
  const workers = JSON.parse(result.content[0].text);
  assert.deepEqual(workers.map((worker: any) => worker.running), [false, true, false]);
});

test("a plan that cannot be read stops the call and stays as it was", async () => {
  const good = readFileSync(join(root, ".jsmhq/plan.json"), "utf8");
  writePlanText(root, "{ not json");
  const { result } = await ask("tools/call", { name: "create_board", arguments: { title: "Broken" } });
  assert.equal(result.isError, true);
  assert.match(result.content[0].text, /plan\.json could not be read/);
  assert.equal(readFileSync(join(root, ".jsmhq/plan.json"), "utf8"), "{ not json");
  writePlanText(root, good);
});

test("it answers what it does not know without falling over", async () => {
  assert.deepEqual((await ask("ping", undefined)).result, {});
  assert.equal((await ask("resources/list", {})).error.code, -32601);
  assert.equal((await ask("tools/call", { arguments: {} })).error.code, -32602);
  const broken = await post("{ not json");
  assert.equal(broken.status, 400);
  assert.equal((await broken.json()).error.code, -32700);
  assert.equal((await fetch(url, { method: "GET", headers: { Authorization: `Bearer ${token}`, "X-HQ-Agent": "mauro" } })).status, 405);
  assert.equal((await fetch(url.replace("/mcp", "/other"))).status, 404);
  assert.equal(existsSync(join(root, ".jsmhq/plan.json")), true);
});

test("a message reaches an idle agent in its terminal", async () => {
  const { result } = await say("mauro", "nana", "Start with the test.");
  assert.equal(result.content[0].text, "Sent to Nana.");
  await sleep(120);
  assert.deepEqual(typed, [
    "hq-demo-nana < [HQ] Message from Mauro: Start with the test.  (Reply with send_message only if a reply is needed.)",
  ]);
});

test("a busy agent gets its messages when it stops, and only once", async () => {
  assert.equal((await hook("nana", "UserPromptSubmit", { prompt: "go" })).status, 204);
  await say("camilin", "nana", "The page is ready.");
  await sleep(120);
  assert.equal(typed.length, 1);
  const stopped = await hook("nana", "Stop");
  assert.equal(stopped.status, 200);
  assert.deepEqual(await stopped.json(), {
    decision: "block",
    reason: "[HQ] Message from Camilin: The page is ready.  (Reply with send_message only if a reply is needed.)",
  });
  assert.equal((await hook("nana", "Stop")).status, 204);
  assert.equal(typed.length, 1);
});

test("a message for an agent that is off waits on disk", async () => {
  await say("nana", "camilin", "For when you are back.");
  await sleep(120);
  assert.equal(typed.length, 1);
  const inbox = JSON.parse(readFileSync(join(home, "leader-inbox.json"), "utf8"));
  assert.deepEqual(inbox.camilin.map((letter: any) => letter.text), ["For when you are back."]);
});

test("a hook needs the token, a known agent and a known event", async () => {
  assert.equal((await hook("nana", "Stop", {}, "wrong")).status, 401);
  assert.equal((await hook("pedro", "Stop")).status, 404);
  assert.equal((await hook("nana", "Dance")).status, 404);
  assert.equal((await fetch(`${base}/hook/nana/Stop`, { headers: { Authorization: `Bearer ${token}` } })).status, 405);
  const empty = await fetch(`${base}/hook/nana/PreToolUse`, { method: "POST", headers: { Authorization: `Bearer ${token}` } });
  assert.equal(empty.status, 204);
});
