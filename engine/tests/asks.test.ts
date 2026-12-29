import assert from "node:assert/strict";
import { readFileSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { addAsk, listAsks, settleAsk } from "../src/asks.ts";
import { take, waiting } from "../src/inbox.ts";
import { readTeam } from "../src/team.ts";
import { copyDemo, emptyHome } from "./helpers.ts";

const team = readTeam(copyDemo());
const need = { fromId: "nana", taskId: "DMO-T02", title: " Put  the test key\nin .env ", details: " Add LAMP_KEY to apps/web/.env. ", waiting: true };

test("what an agent asks is kept as HQ kept it, for the user only", () => {
  const home = emptyHome();
  const ask = addAsk(home, need);
  assert.match(ask.id, /^ai[a-z0-9]+$/);
  const { id, at, ...rest } = JSON.parse(readFileSync(join(home, "action-items.json"), "utf8"))[0];
  assert.equal(id, ask.id);
  assert.ok(!Number.isNaN(Date.parse(at)));
  assert.deepEqual(rest, {
    fromId: "nana",
    taskId: "DMO-T02",
    title: "Put the test key in .env",
    details: "Add LAMP_KEY to apps/web/.env.",
    waiting: true,
    status: "open",
    note: null,
    closedAt: null,
  });
  assert.equal(statSync(join(home, "action-items.json")).mode & 0o777, 0o600);
});

test("an ask needs a title and the steps", () => {
  const home = emptyHome();
  assert.throws(() => addAsk(home, { ...need, title: "  " }), /short title/);
  assert.throws(() => addAsk(home, { ...need, details: "" }), /steps in details/);
  assert.deepEqual(listAsks(home), []);
});

test("the agent is told when the user did it, once", () => {
  const home = emptyHome();
  const ask = addAsk(home, need);
  const settled = settleAsk(home, team, ask.id, "done", " The key is a test one. ");
  assert.deepEqual({ status: settled?.status, note: settled?.note }, { status: "done", note: "The key is a test one." });
  assert.ok(settled?.closedAt);
  assert.deepEqual(take(home, "nana").map((letter) => [letter.from, letter.text]), [
    [null, 'The user did what you asked: "Put the test key in .env". Note from the user: The key is a test one. Go on with it.'],
  ]);
  assert.equal(settleAsk(home, team, ask.id, "dismissed"), null);
  assert.equal(settleAsk(home, team, "ai-nothing", "done"), null);
  assert.deepEqual(waiting(home), []);
  assert.equal(listAsks(home)[0].status, "done");
});

test("the agent is told when the user will not do it", () => {
  const home = emptyHome();
  const ask = addAsk(home, need);
  settleAsk(home, team, ask.id, "dismissed", "use the fake one");
  assert.deepEqual(take(home, "nana").map((letter) => letter.text), [
    'The user will not do what you asked: "Put the test key in .env". Note from the user: use the fake one. Go on without it, or find another way.',
  ]);
  settleAsk(home, team, addAsk(home, need).id, "dismissed");
  assert.deepEqual(take(home, "nana").map((letter) => letter.text), [
    'The user will not do what you asked: "Put the test key in .env". Go on without it, or find another way.',
  ]);
});

test("open asks come first and a broken file starts over", () => {
  const home = emptyHome();
  const first = addAsk(home, need);
  addAsk(home, { ...need, title: "Second" });
  settleAsk(home, team, first.id, "done");
  assert.deepEqual(listAsks(home).map((ask) => ask.status).sort(), ["done", "open"]);
  writeFileSync(join(home, "action-items.json"), "{ not json");
  assert.deepEqual(listAsks(home), []);
  writeFileSync(join(home, "action-items.json"), '{"not":"a list"}');
  assert.deepEqual(listAsks(home), []);
});
