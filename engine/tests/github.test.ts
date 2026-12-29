import assert from "node:assert/strict";
import { statSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { join } from "node:path";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { follow, taskIdOf, type PullRequest } from "../src/github.ts";
import { take, waiting } from "../src/inbox.ts";
import { startEngine } from "../src/server.ts";
import { readTeam } from "../src/team.ts";
import type { Tmux } from "../src/tmux.ts";
import { copyDemo, emptyHome, planOf } from "./helpers.ts";

function setup() {
  const root = copyDemo();
  const home = emptyHome();
  const team = readTeam(root);
  return {
    root,
    home,
    look: (...prs: PullRequest[]) => follow(root, home, team, prs),
    task: (id: string) => planOf(root).tasks.find((candidate) => candidate.id === id),
    told: (agentId: string) => take(home, agentId).map((letter) => letter.text),
  };
}

function pr(number: number, title: string, state: PullRequest["state"] = "OPEN", mergeable = "MERGEABLE"): PullRequest {
  return { number, title, state, mergeable };
}

const REVIEW = "[DMO-T02] feat(db): keep every lamp";
const LAMPS = "[DMO-T03] feat(ui): show the lamps";

test("a pull request names its task at the start of its title", () => {
  assert.equal(taskIdOf("[GEM-T11] feat(ui): ask Grit"), "GEM-T11");
  assert.equal(taskIdOf("[b1-t02] chore: tidy"), "b1-t02");
  assert.equal(taskIdOf("feat(ui): ask Grit [GEM-T11]"), null);
  assert.equal(taskIdOf("[WIP] feat: something"), null);
});

test("the first look brings the board up to date and tells nobody", () => {
  const { home, look, task } = setup();
  look(pr(12, REVIEW, "MERGED"), pr(13, LAMPS));
  assert.equal(task("DMO-T02")?.status, "done");
  assert.deepEqual({ status: task("DMO-T03")?.status, prNumber: task("DMO-T03")?.prNumber }, { status: "in-review", prNumber: 13 });
  assert.deepEqual(waiting(home), []);
});

test("a merged pull request finishes its task and the lead is told once", () => {
  const { look, task, told } = setup();
  look(pr(12, REVIEW));
  look(pr(12, REVIEW, "MERGED", "UNKNOWN"));
  look(pr(12, REVIEW, "MERGED", "UNKNOWN"));
  assert.equal(task("DMO-T02")?.status, "done");
  assert.deepEqual(told("mauro"), [
    `PR #12 (${REVIEW}) was merged; DMO-T02 is done. Assign the next task if anything is waiting.`,
  ]);
});

test("a pull request seen for the first time already merged is told too", () => {
  const { look, told } = setup();
  look(pr(12, REVIEW));
  look(pr(12, REVIEW), pr(14, "docs: fix a typo", "MERGED"));
  assert.deepEqual(told("mauro"), ["PR #14 (docs: fix a typo) was merged. Assign the next task if anything is waiting."]);
});

test("an open pull request puts its task in review", () => {
  const { home, look, task } = setup();
  look();
  look(pr(13, LAMPS));
  assert.deepEqual({ status: task("DMO-T03")?.status, prNumber: task("DMO-T03")?.prNumber }, { status: "in-review", prNumber: 13 });
  look(pr(15, LAMPS));
  assert.equal(task("DMO-T03")?.prNumber, 15);
  assert.deepEqual(waiting(home), []);
});

test("a blocked or finished task is left as the team set it", () => {
  const { look, task } = setup();
  look(pr(16, "[DMO-T05] feat(ui): pick the color"), pr(17, "[DMO-T01] feat(core): count the lamps"));
  assert.equal(task("DMO-T05")?.status, "blocked");
  assert.deepEqual({ status: task("DMO-T01")?.status, prNumber: task("DMO-T01")?.prNumber }, { status: "done", prNumber: 11 });
});

test("the author is told once when its pull request conflicts", () => {
  const { look, told } = setup();
  look(pr(13, LAMPS));
  look(pr(13, LAMPS, "OPEN", "CONFLICTING"));
  look(pr(13, LAMPS, "OPEN", "UNKNOWN"));
  look(pr(13, LAMPS, "OPEN", "CONFLICTING"));
  assert.deepEqual(told("camilin"), [
    "Your PR #13 has conflicts with main. Pull main, merge it into your branch, fix the conflicts and push.",
  ]);
  look(pr(13, LAMPS, "OPEN", "MERGEABLE"));
  look(pr(13, LAMPS, "OPEN", "CONFLICTING"));
  assert.equal(told("camilin").length, 1);
});

test("a pull request closed without merging changes nothing", () => {
  const { home, look, task } = setup();
  look(pr(12, REVIEW));
  look(pr(12, REVIEW, "CLOSED"));
  assert.equal(task("DMO-T02")?.status, "in-review");
  assert.deepEqual(waiting(home), []);
});

test("the plan file is not written when nothing changed", async () => {
  const { root, look } = setup();
  const before = statSync(join(root, ".jsmhq/plan.json")).mtimeMs;
  await sleep(20);
  look(pr(12, REVIEW), pr(20, "feat: no task"), pr(21, "[ZZZ-T01] feat: unknown task"));
  assert.equal(statSync(join(root, ".jsmhq/plan.json")).mtimeMs, before);
});

test("the engine looks at the pull requests by itself, and survives when it cannot", async () => {
  const root = copyDemo();
  const tmux: Tmux = { sessions: () => new Map(), type: () => false, enter: () => false };
  let looks = 0;
  const pullRequests = async (repo: string) => {
    looks += 1;
    assert.equal(repo, "example/demo");
    if (looks === 1) throw new Error("gh: not logged in");
    return [pr(12, REVIEW, "MERGED")];
  };
  const server = await startEngine({ root, home: emptyHome(), port: 0, tmux, pullRequests, watchEveryMs: 15 });
  try {
    await sleep(120);
    assert.ok(looks >= 2 && (server.address() as AddressInfo).port > 0);
    assert.equal(planOf(root).tasks.find((task) => task.id === "DMO-T02")?.status, "done");
  } finally {
    server.close();
  }
});
