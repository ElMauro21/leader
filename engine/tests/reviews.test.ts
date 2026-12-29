import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { dependsOn, order, reviewsFile, writeReviews, type OpenPullRequest } from "../src/reviews.ts";
import { startEngine } from "../src/server.ts";
import { readPlan } from "../src/store.ts";
import { copyDemo, emptyHome, fakeTmux } from "./helpers.ts";

function open(number: number, title: string, more: Partial<OpenPullRequest> = {}): OpenPullRequest {
  return {
    number,
    title,
    branch: `feat/nana-${number}`,
    draft: false,
    mergeable: "MERGEABLE",
    body: "",
    files: [`src/only-${number}.ts`],
    commits: [`c${number}`],
    ...more,
  };
}

const plan = () => readPlan(copyDemo());
const line = (prs: OpenPullRequest[]) => order(prs, plan()).map((review) => `#${review.number} ${review.state}`);

test("a body names the pull requests it depends on", () => {
  assert.deepEqual(dependsOn("Depends on #12"), [12]);
  assert.deepEqual(dependsOn("depends on: #12, #14 and #15.\nDepends on #20"), [12, 14, 15, 20]);
  assert.deepEqual(dependsOn("Closes #12. It depends on nothing."), []);
});

test("pull requests that touch nothing in common are all ready, the oldest first", () => {
  assert.deepEqual(line([open(21, "feat: b"), open(20, "feat: a")]), ["#20 ready", "#21 ready"]);
});

test("one that changes a file an older one changes goes after it, and says which file", () => {
  const reviews = order(
    [open(21, "feat: b", { files: ["src/a.ts", "src/b.ts"] }), open(20, "feat: a", { files: ["src/a.ts"] })],
    plan(),
  );
  assert.deepEqual(reviews.map((review) => review.state), ["ready", "wait"]);
  assert.deepEqual(reviews[1].after, [{ number: 20, why: "shares src/a.ts" }]);
  assert.deepEqual(reviews[0].after, []);
});

test("several shared files are counted", () => {
  const files = ["src/a.ts", "src/b.ts", "src/c.ts"];
  const [, later] = order([open(20, "feat: a", { files }), open(21, "feat: b", { files })], plan());
  assert.equal(later.after[0].why, "shares 3 files");
});

test("one that says it depends on a newer one goes after it", () => {
  const reviews = order([open(20, "feat: a", { body: "Depends on #21" }), open(21, "feat: b")], plan());
  assert.deepEqual(reviews.map((review) => review.number), [21, 20]);
  assert.deepEqual(reviews[1].after, [{ number: 21, why: "depends on it" }]);
});

test("a dependency that is no longer open does not hold anything back", () => {
  assert.deepEqual(line([open(20, "feat: a", { body: "Depends on #7" })]), ["#20 ready"]);
});

test("one built on another's commits goes after it, and not the other way round", () => {
  const reviews = order(
    [open(20, "feat: top", { commits: ["base1", "top1"] }), open(21, "feat: base", { commits: ["base1"] })],
    plan(),
  );
  assert.deepEqual(reviews.map((review) => review.number), [21, 20]);
  assert.deepEqual(reviews[1].after, [{ number: 21, why: "built on it" }]);
  assert.deepEqual(reviews[0].after, []);
});

test("one whose task needs another's task goes after it", () => {
  const reviews = order([open(30, "[DMO-T03] feat(ui): show the lamps"), open(31, "[DMO-T02] feat(db): keep every lamp")], plan());
  assert.deepEqual(reviews.map((review) => review.number), [31, 30]);
  assert.equal(reviews[1].taskId, "DMO-T03");
  assert.deepEqual(reviews[1].after, [{ number: 31, why: "its task needs DMO-T02" }]);
});

test("several reasons for the same one are told together", () => {
  const [, later] = order(
    [open(20, "feat: a", { files: ["src/a.ts"] }), open(21, "feat: b", { files: ["src/a.ts"], body: "depends on #20" })],
    plan(),
  );
  assert.deepEqual(later.after, [{ number: 20, why: "depends on it, shares src/a.ts" }]);
});

test("a draft and one with conflicts say so, and keep their place in the order", () => {
  const reviews = order(
    [
      open(20, "feat: a", { files: ["src/a.ts"], mergeable: "CONFLICTING" }),
      open(21, "feat: b", { files: ["src/a.ts"], draft: true }),
      open(22, "feat: c", { mergeable: "UNKNOWN" }),
    ],
    plan(),
  );
  assert.deepEqual(reviews.map((review) => `#${review.number} ${review.state}`), ["#20 conflict", "#21 draft", "#22 ready"]);
  assert.equal(reviews[1].after[0].number, 20);
});

test("a chain is followed to its end, and a circle does not hang", () => {
  const files = ["src/a.ts"];
  assert.deepEqual(line([open(22, "c", { files }), open(21, "b", { files }), open(20, "a", { files })]), ["#20 ready", "#21 wait", "#22 wait"]);
  const circle = order([open(20, "a", { body: "depends on #21" }), open(21, "b", { body: "depends on #20" })], plan());
  assert.deepEqual(circle.map((review) => review.number), [20, 21]);
});

test("the order is kept in a file with the moment it was worked out", () => {
  const home = emptyHome();
  writeReviews(home, order([open(20, "feat: a")], plan()), 1_700_000_000_999);
  const kept = JSON.parse(readFileSync(reviewsFile(home), "utf8"));
  assert.equal(kept.at, 1_700_000_000);
  assert.deepEqual(kept.reviews, [{ number: 20, title: "feat: a", taskId: null, branch: "feat/nana-20", state: "ready", after: [] }]);
});

test("the engine keeps the order by itself, and asks for the open ones only when there are any", async () => {
  const root = copyDemo();
  const home = emptyHome();
  let state: "OPEN" | "MERGED" = "OPEN";
  let asked = 0;
  const pullRequests = async () => [{ number: 30, title: "feat: a", state, mergeable: "MERGEABLE" }];
  const openPullRequests = async (repo: string) => {
    asked += 1;
    assert.equal(repo, "example/demo");
    return [open(30, "feat: a")];
  };
  const server = await startEngine({ root, home, port: 0, tmux: fakeTmux(), pullRequests, openPullRequests, watchEveryMs: 15 });
  try {
    await sleep(120);
    assert.ok(asked >= 1);
    assert.deepEqual(JSON.parse(readFileSync(reviewsFile(home), "utf8")).reviews.map((review: { number: number }) => review.number), [30]);
    state = "MERGED";
    await sleep(60);
    const before = asked;
    await sleep(90);
    assert.equal(asked, before);
    assert.deepEqual(JSON.parse(readFileSync(reviewsFile(home), "utf8")).reviews, []);
  } finally {
    server.close();
  }
});
