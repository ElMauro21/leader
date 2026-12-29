import assert from "node:assert/strict";
import { test } from "node:test";
import { deliver } from "../src/deliver.ts";
import { post, waiting } from "../src/inbox.ts";
import { readTeam } from "../src/team.ts";
import type { Tmux } from "../src/tmux.ts";
import { noteHook } from "../src/turns.ts";
import { copyDemo, emptyHome, fakeTmux } from "./helpers.ts";

const team = readTeam(copyDemo());

function quietTmux(quiet: Record<string, number>, works = true) {
  const tmux = fakeTmux(quiet);
  if (!works) tmux.type = () => false;
  return { tmux: tmux as Tmux, typed: tmux.typed };
}

function setup(quiet: Record<string, number>, works = true) {
  const home = emptyHome();
  post(home, "nana", { from: "mauro", text: "Start with the test." });
  return { home, ...quietTmux(quiet, works) };
}

const run = (home: string, tmux: Tmux) => deliver({ home, team, tmux, gapMs: 0, submitWaitMs: 5 });

test("an idle agent gets its messages typed and sent", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-nana": 30 });
  noteHook(home, "nana", "Stop");
  await run(home, tmux);
  assert.deepEqual(typed[0], ["hq-demo-nana", "[HQ] Message from Mauro: Start with the test.  (Reply with send_message only if a reply is needed.)"]);
  assert.deepEqual(typed[1], ["hq-demo-nana", "<enter>"]);
  assert.deepEqual(waiting(home), []);
});

test("enter is pressed again when the agent did not start", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-nana": 30 });
  await run(home, tmux);
  assert.deepEqual(typed.map(([, text]) => text).slice(1), ["<enter>", "<enter>"]);
});

test("enter is pressed once when the agent started", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-nana": 30 });
  tmux.enter = (session) => {
    typed.push([session, "<enter>"]);
    noteHook(home, "nana", "UserPromptSubmit");
    return true;
  };
  await run(home, tmux);
  assert.deepEqual(typed.map(([, text]) => text).slice(1), ["<enter>"]);
});

test("nothing is typed into an agent that is in the middle of a turn", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-nana": 30 });
  noteHook(home, "nana", "UserPromptSubmit");
  await run(home, tmux);
  assert.deepEqual(typed, []);
  assert.deepEqual(waiting(home), ["nana"]);
});

test("nothing is typed into an agent that waits for the user's answer", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-nana": 30 });
  noteHook(home, "nana", "Notification", { message: "Claude needs your permission to use Bash" });
  await run(home, tmux);
  assert.deepEqual(typed, []);
  assert.deepEqual(waiting(home), ["nana"]);
});

test("nothing is typed while the terminal is still moving", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-nana": 1 });
  await run(home, tmux);
  assert.deepEqual(typed, []);
  assert.deepEqual(waiting(home), ["nana"]);
});

test("a message for an agent that is off waits", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-camilin": 30 });
  await run(home, tmux);
  assert.deepEqual(typed, []);
  assert.deepEqual(waiting(home), ["nana"]);
});

test("a session started by leader is found too", async () => {
  const { home, tmux, typed } = setup({ "leader-demo-nana": 30 });
  await run(home, tmux);
  assert.equal(typed[0][0], "leader-demo-nana");
});

test("an agent whose session ended is not typed into", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-nana": 30 });
  noteHook(home, "nana", "SessionEnd");
  await run(home, tmux);
  assert.deepEqual(typed, []);
});

test("a message that could not be typed is kept", async () => {
  const { home, tmux, typed } = setup({ "hq-demo-nana": 30 }, false);
  await run(home, tmux);
  assert.deepEqual(typed, []);
  assert.deepEqual(waiting(home), ["nana"]);
});
