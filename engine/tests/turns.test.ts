import assert from "node:assert/strict";
import { test } from "node:test";
import { post } from "../src/inbox.ts";
import { readTeam } from "../src/team.ts";
import { answerHook, askingNote, turnOf } from "../src/turns.ts";
import { copyDemo, emptyHome } from "./helpers.ts";

const team = readTeam(copyDemo());

test("the hooks say whether an agent is in the middle of a turn", () => {
  const home = emptyHome();
  assert.equal(turnOf(home, "nana"), "unknown");
  const steps: [string, Record<string, unknown>, string][] = [
    ["SessionStart", {}, "closed"],
    ["UserPromptSubmit", { prompt: "go" }, "open"],
    ["PreToolUse", { tool_name: "Bash" }, "open"],
    ["PostToolUse", {}, "open"],
    ["Notification", { message: "Claude needs your permission to use Bash" }, "asking"],
    ["PostToolUse", {}, "open"],
    ["Stop", {}, "closed"],
    ["Notification", { notification_type: "idle_prompt" }, "closed"],
    ["SessionEnd", {}, "ended"],
  ];
  for (const [event, body, turn] of steps) {
    assert.deepEqual(answerHook(home, team, "nana", event, body), { status: 204 });
    assert.equal(turnOf(home, "nana"), turn, event);
  }
  assert.equal(turnOf(home, "camilin"), "unknown");
});

test("a tool in use opens only a turn nobody announced", () => {
  const home = emptyHome();
  answerHook(home, team, "nana", "PreToolUse", { tool_name: "Bash" });
  assert.equal(turnOf(home, "nana"), "open");
  answerHook(home, team, "nana", "Stop", {});
  answerHook(home, team, "nana", "PostToolUse", {});
  assert.equal(turnOf(home, "nana"), "closed");
});

test("an agent that asks in its terminal is marked, with what it asks", () => {
  const home = emptyHome();
  answerHook(home, team, "nana", "UserPromptSubmit", {});
  assert.equal(askingNote(home, "nana"), null);
  answerHook(home, team, "nana", "Notification", { message: "Claude needs your\npermission to use Bash" });
  assert.equal(turnOf(home, "nana"), "asking");
  assert.equal(askingNote(home, "nana"), "Claude needs your permission to use Bash");
  answerHook(home, team, "nana", "Notification", {});
  assert.equal(askingNote(home, "nana"), "It needs you in its terminal.");
  answerHook(home, team, "nana", "PreToolUse", {});
  assert.equal(askingNote(home, "nana"), null);
});

test("an agent that stops with messages waiting goes on with them", () => {
  const home = emptyHome();
  answerHook(home, team, "nana", "UserPromptSubmit", {});
  post(home, "nana", { from: "mauro", text: "One more thing." });
  assert.deepEqual(answerHook(home, team, "nana", "Stop", {}), {
    status: 200,
    body: {
      decision: "block",
      reason: "[HQ] Message from Mauro: One more thing.  (Reply with send_message only if a reply is needed.)",
    },
  });
  assert.equal(turnOf(home, "nana"), "open");
  assert.deepEqual(answerHook(home, team, "nana", "Stop", {}), { status: 204 });
  assert.equal(turnOf(home, "nana"), "closed");
});

test("a hook from nobody, or one it does not know, is not found", () => {
  const home = emptyHome();
  assert.deepEqual(answerHook(home, team, "pedro", "Stop", {}), { status: 404 });
  assert.deepEqual(answerHook(home, team, "nana", "Dance", {}), { status: 404 });
  assert.equal(turnOf(home, "nana"), "unknown");
});
