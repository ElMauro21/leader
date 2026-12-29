import assert from "node:assert/strict";
import { readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { describe, post, putBack, take, waiting } from "../src/inbox.ts";
import { readTeam } from "../src/team.ts";
import { copyDemo, emptyHome } from "./helpers.ts";

const team = readTeam(copyDemo());

test("a message waits for its reader, and is taken once", () => {
  const home = emptyHome();
  post(home, "nana", { from: "mauro", text: "Start with the test." });
  post(home, "nana", { from: null, text: "PR #4 was merged." });
  post(home, "camilin", { from: "nana", text: "The action is ready." });
  assert.deepEqual(waiting(home), ["nana", "camilin"]);
  assert.deepEqual(take(home, "nana").map((item) => item.text), ["Start with the test.", "PR #4 was merged."]);
  assert.deepEqual(take(home, "nana"), []);
  assert.deepEqual(waiting(home), ["camilin"]);
});

test("the inbox is a file only its owner can read", () => {
  const home = emptyHome();
  post(home, "nana", { from: "mauro", text: "hello" });
  const file = join(home, "leader-inbox.json");
  assert.equal(statSync(file).mode & 0o777, 0o600);
  assert.deepEqual(Object.keys(JSON.parse(readFileSync(file, "utf8"))), ["nana"]);
});

test("what could not be delivered goes back in front", () => {
  const home = emptyHome();
  post(home, "nana", { from: "mauro", text: "first" });
  const taken = take(home, "nana");
  post(home, "nana", { from: "mauro", text: "second" });
  putBack(home, "nana", taken);
  assert.deepEqual(take(home, "nana").map((item) => item.text), ["first", "second"]);
});

test("an empty message is refused and a long one is cut", () => {
  const home = emptyHome();
  assert.throws(() => post(home, "nana", { from: "mauro", text: "  \n " }), /empty/);
  post(home, "nana", { from: "mauro", text: "a".repeat(5000) });
  assert.equal(take(home, "nana")[0].text.length, 2000);
});

test("messages are read as one line that says who wrote each", () => {
  const line = describe(team, [
    { from: "nana", text: "DMO-T02 sent for review\n(PR #12)" },
    { from: null, text: "PR #11 was merged." },
  ]);
  assert.equal(
    line,
    "[HQ] Message from Nana: DMO-T02 sent for review (PR #12)  ·  [HQ] PR #11 was merged.  (Reply with send_message only if a reply is needed.)",
  );
  assert.equal(describe(team, [{ from: null, text: "PR #11 was merged." }]), "[HQ] PR #11 was merged.");
  assert.equal(describe(team, [{ from: "gone", text: "hi" }]), "[HQ] Message from gone: hi  (Reply with send_message only if a reply is needed.)");
});
