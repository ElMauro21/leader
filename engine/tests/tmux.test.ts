import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import type { AddressInfo } from "node:net";
import { readFileSync } from "node:fs";
import { startEngine } from "../src/server.ts";
import { realTmux } from "../src/tmux.ts";
import { copyDemo, emptyHome } from "./helpers.ts";

const command = ["tmux", "-S", join(mkdtempSync(join(tmpdir(), "leader-tmux-")), "sock"), "-f", "/dev/null"];
const call = (...args: string[]) => execFileSync(command[0], [...command.slice(1), ...args], { encoding: "utf8" });
const tmux = realTmux(command);
after(() => call("kill-server"));

call("new-session", "-d", "-s", "hq-demo-nana", "-x", "120", "-y", "20", "cat");
call("new-session", "-d", "-s", "hq-demo-nana-2", "-x", "120", "-y", "20", "cat");

async function screen(session: string): Promise<string[]> {
  await sleep(150);
  return call("capture-pane", "-p", "-t", `=${session}:`).split("\n").filter(Boolean);
}

test("it lists the sessions and how long each has been still", () => {
  const sessions = tmux.sessions();
  assert.deepEqual([...sessions.keys()].sort(), ["hq-demo-nana", "hq-demo-nana-2"]);
  const quiet = sessions.get("hq-demo-nana");
  assert.ok(quiet !== undefined && quiet >= 0 && quiet < 30);
});

test("a line is typed exactly as written, into that session only", async () => {
  const line = "-l [HQ] it's \"done\"; $HOME `x` #{pane_id} ñ ·;";
  assert.equal(tmux.type("hq-demo-nana", line), true);
  assert.deepEqual(await screen("hq-demo-nana"), [line]);
  assert.equal(tmux.enter("hq-demo-nana"), true);
  assert.deepEqual(await screen("hq-demo-nana"), [line, line]);
  assert.deepEqual(await screen("hq-demo-nana-2"), []);
});

test("a session whose program ended, with its screen kept, is told from one that runs", async () => {
  const program = "echo 'claude --resume 0e8798e7-9d4d-4c71-9d3f-b1cbf0b2cafc'; sleep 0.4";
  call("new-session", "-d", "-s", "hq-demo-gone", "-x", "120", "-y", "20", program);
  call("set-option", "-t", "hq-demo-gone", "remain-on-exit", "on");
  assert.equal(tmux.ended("hq-demo-gone"), false);
  await sleep(700);
  assert.equal(tmux.sessions().has("hq-demo-gone"), true);
  assert.equal(tmux.ended("hq-demo-gone"), true);
  assert.match(tmux.screen("hq-demo-gone"), /--resume 0e8798e7/);
  assert.equal(tmux.ended("hq-demo-nana"), false);
  assert.equal(tmux.ended("hq-demo-nobody"), false);
  call("kill-session", "-t", "hq-demo-gone");
});

test("a started session has no bar of tmux's own, takes the mouse and keeps its last screen", async () => {
  assert.equal(tmux.start("hq-demo-new", tmpdir(), ["sh", "-c", "echo bye; sleep 0.3"]), true);
  const option = (name: string) => call("show-options", "-A", "-t", "=hq-demo-new:", "-v", name).trim();
  assert.equal(call("show-options", "-t", "hq-demo-new", "-v", "status").trim(), "off");
  assert.equal(call("show-options", "-t", "hq-demo-new", "-v", "mouse").trim(), "on");
  assert.equal(tmux.ended("hq-demo-new"), false);
  await sleep(700);
  assert.equal(tmux.sessions().has("hq-demo-new"), true);
  assert.equal(tmux.ended("hq-demo-new"), true);
  assert.match(option("remain-on-exit"), /^on/);
  assert.match(tmux.screen("hq-demo-new"), /bye/);
  assert.equal(tmux.kill("hq-demo-new"), true);
});

test("typing into a session that does not exist says so", () => {
  assert.equal(tmux.type("hq-demo-nobody", "hello"), false);
  assert.equal(tmux.enter("hq-demo"), false);
});

test("without a tmux server there are no sessions", () => {
  assert.deepEqual(realTmux(["tmux", "-S", "/nonexistent/sock"]).sessions(), new Map());
});

test("from one agent's tool to the other agent's real terminal", async () => {
  const home = emptyHome();
  const server = await startEngine({
    root: copyDemo(),
    home,
    port: 0,
    tmux,
    quietSeconds: 0,
    deliverEveryMs: 50,
    submitWaitMs: 50,
    pullRequests: null,
  });
  try {
    const response = await fetch(`http://127.0.0.1:${(server.address() as AddressInfo).port}/mcp`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${readFileSync(join(home, "agent-token"), "utf8").trim()}`,
        "X-HQ-Agent": "camilin",
      },
      body: JSON.stringify({
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: { name: "send_message", arguments: { to: "nana", text: "Is the action ready?" } },
      }),
    });
    assert.equal(response.status, 200);
    await sleep(400);
    const line = "[HQ] Message from Camilin: Is the action ready?  (Reply with send_message only if a reply is needed.)";
    assert.deepEqual((await screen("hq-demo-nana-2")).length, 0);
    assert.deepEqual((await screen("hq-demo-nana")).slice(-2), [line, line]);
  } finally {
    server.close();
  }
});
