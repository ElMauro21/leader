import assert from "node:assert/strict";
import { test } from "node:test";
import { addBoard, addTask, changeTask, giveTask, isBusy, reportTask, taskOf, type Plan } from "../src/plan.ts";

function plan(): Plan {
  return {
    boards: [{ id: "DMO", title: "Demo board", status: "active", order: 0 }],
    tasks: [],
  };
}

test("a board is named by the initials of its title", () => {
  const p = plan();
  assert.equal(addBoard(p, "La hoja del ikigai", true).id, "LHD");
  assert.equal(addBoard(p, "Grit escribe mi ikigai", false).status, "planned");
  assert.deepEqual(p.boards.map((b) => b.order), [0, 1, 2]);
});

test("two boards with the same initials get different ids", () => {
  const p = plan();
  assert.equal(addBoard(p, "Dry market offer", true).id, "DMO2");
  assert.equal(addBoard(p, "Deep mine ore", true).id, "DMO3");
});

test("a board needs a title", () => {
  assert.throws(() => addBoard(plan(), "   ", true), /title/);
});

test("a task is numbered inside its board", () => {
  const p = plan();
  assert.equal(addTask(p, { title: "feat: one" }).id, "DMO-T01");
  const second = addTask(p, { title: "feat: two", needs: ["dmo-t01"], files: ["a.ts"] });
  assert.equal(second.id, "DMO-T02");
  assert.deepEqual(second.needs, ["DMO-T01"]);
  assert.deepEqual(
    { status: second.status, ownerId: second.ownerId, prNumber: second.prNumber, note: second.note },
    { status: "todo", ownerId: null, prNumber: null, note: null },
  );
});

test("a task without a board goes to the first active one", () => {
  const p = plan();
  p.boards.unshift({ id: "OLD", title: "Old", status: "planned", order: 5 });
  p.boards.push({ id: "NXT", title: "Next", status: "active", order: 1 });
  assert.equal(addTask(p, { title: "feat: one" }).boardId, "DMO");
});

test("a task refuses a board or a need that does not exist", () => {
  const p = plan();
  assert.throws(() => addTask(p, { title: "feat: one", boardId: "NOPE" }), /No board NOPE.*DMO/);
  assert.throws(() => addTask(p, { title: "feat: one", needs: ["DMO-T09"] }), /No task DMO-T09/);
  assert.equal(p.tasks.length, 0);
});

test("a task number is never used twice", () => {
  const p = plan();
  addTask(p, { title: "feat: one" });
  addTask(p, { title: "feat: two" });
  p.tasks.shift();
  assert.equal(addTask(p, { title: "feat: three" }).id, "DMO-T03");
});

test("changing a task keeps what was not named", () => {
  const p = plan();
  const task = addTask(p, { title: "feat: one", description: "Goal: one." });
  Object.assign(task, { extra: "kept" });
  const changed = changeTask(p, "dmo-t01", { title: "feat: uno", status: "blocked" });
  assert.deepEqual(
    { title: changed.title, description: changed.description, status: changed.status },
    { title: "feat: uno", description: "Goal: one.", status: "blocked" },
  );
  assert.equal((changed as Record<string, unknown>).extra, "kept");
  assert.throws(() => changeTask(p, "DMO-T07", { title: "x" }), /No task DMO-T07/);
});

test("a task that was done and is given again starts over", () => {
  const p = plan();
  addTask(p, { title: "feat: one" });
  changeTask(p, "DMO-T01", { status: "done" });
  const given = giveTask(p, "DMO-T01", "nana");
  assert.deepEqual({ ownerId: given.ownerId, status: given.status }, { ownerId: "nana", status: "todo" });
});

test("an agent's task is the one in progress, then the next to start", () => {
  const p = plan();
  for (const title of ["feat: one", "feat: two", "feat: three"]) addTask(p, { title });
  for (const id of ["DMO-T01", "DMO-T02", "DMO-T03"]) giveTask(p, id, "nana");
  assert.equal(taskOf(p, "nana")?.id, "DMO-T01");
  changeTask(p, "DMO-T03", { status: "in-progress" });
  assert.equal(taskOf(p, "nana")?.id, "DMO-T03");
  changeTask(p, "DMO-T03", { status: "in-review" });
  changeTask(p, "DMO-T01", { status: "done" });
  assert.equal(taskOf(p, "nana")?.id, "DMO-T02");
  changeTask(p, "DMO-T02", { status: "done" });
  assert.equal(taskOf(p, "nana")?.id, "DMO-T03");
  assert.equal(taskOf(p, "camilin"), undefined);
});

test("an agent is busy only with work it can do now", () => {
  const p = plan();
  addTask(p, { title: "feat: one" });
  assert.equal(isBusy(p, "nana"), false);
  giveTask(p, "DMO-T01", "nana");
  assert.equal(isBusy(p, "nana"), true);
  changeTask(p, "DMO-T01", { status: "in-review" });
  assert.equal(isBusy(p, "nana"), false);
});

test("an agent reports its own task", () => {
  const p = plan();
  addTask(p, { title: "feat: one" });
  giveTask(p, "DMO-T01", "nana");
  const sent = reportTask(p, "nana", { status: "in-review", note: "ready", prNumber: 14 });
  assert.deepEqual(
    { status: sent.status, note: sent.note, prNumber: sent.prNumber },
    { status: "in-review", note: "ready", prNumber: 14 },
  );
  const again = reportTask(p, "nana", { status: "in-progress" });
  assert.deepEqual({ note: again.note, prNumber: again.prNumber }, { note: null, prNumber: 14 });
  assert.throws(() => reportTask(p, "camilin", { status: "done" }), /no task/);
});
