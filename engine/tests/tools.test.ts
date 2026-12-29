import assert from "node:assert/strict";
import { test } from "node:test";
import { readTeam } from "../src/team.ts";
import { callTool, toolsFor, type Context } from "../src/tools.ts";
import { listAsks } from "../src/asks.ts";
import { take, waiting } from "../src/inbox.ts";
import { copyDemo, emptyHome, planOf, writePlanText } from "./helpers.ts";

function as(agentId: string, root = copyDemo(), sessions: string[] = [], home = emptyHome()): Context {
  const team = readTeam(root);
  const me = team.agents.find((agent) => agent.id === agentId);
  assert.ok(me);
  return { root, home, team, me, sessions: () => new Set(sessions) };
}

function read(context: Context, name: string, input: Record<string, unknown> = {}): any {
  const result = callTool(context, name, input);
  assert.equal(result.isError, undefined, result.text);
  return JSON.parse(result.text);
}

test("the lead plans and the others report", () => {
  const lead = toolsFor(as("mauro").me).map((tool) => tool.name);
  const worker = toolsFor(as("nana").me).map((tool) => tool.name);
  assert.deepEqual(lead, [
    "list_workers",
    "get_status",
    "list_tasks",
    "send_message",
    "ask_user",
    "request_access",
    "create_board",
    "create_task",
    "update_task",
    "assign_task",
  ]);
  assert.deepEqual(worker, ["list_workers", "get_status", "list_tasks", "send_message", "ask_user", "request_access", "get_my_task", "set_my_status"]);
});

test("a tool that is not yours explains who has it", () => {
  const nana = as("nana");
  const refused = callTool(nana, "create_board", { title: "Mine" });
  assert.equal(refused.isError, true);
  assert.match(refused.text, /Only the lead can do this\. Ask the lead with send_message\./);
  assert.equal(planOf(nana.root).boards.length, 3);
  assert.match(callTool(as("mauro"), "get_my_task", {}).text, /lead has no task/);
  assert.match(callTool(nana, "fly", {}).text, /No tool fly/);
});

test("the team says who is running and who is free", () => {
  const lead = as("mauro", copyDemo(), ["hq-demo-mauro", "hq-demo-nana", "leader-demo-camilin"]);
  const workers = read(lead, "list_workers");
  assert.deepEqual(
    workers.map((w: any) => [w.id, w.running, w.free, w.task]),
    [
      ["mauro", true, false, null],
      ["nana", true, true, "DMO-T02"],
      ["camilin", true, false, "DMO-T03"],
    ],
  );
  assert.deepEqual(workers.map((w: any) => w.you), [true, false, false]);
  const nobody = read(as("mauro"), "list_workers");
  assert.deepEqual(nobody.map((w: any) => w.running || w.free), [false, false, false]);
});

test("the status counts the tasks of each board", () => {
  const status = read(as("nana"), "get_status");
  assert.deepEqual(
    status.boards.find((board: any) => board.id === "DMO"),
    { id: "DMO", title: "Demo board", status: "active", todo: 1, inProgress: 1, inReview: 1, blocked: 1, done: 1 },
  );
  assert.deepEqual(status.boards.map((board: any) => board.id), ["B1", "DMO", "NXT"]);
});

test("tasks are listed by board, status and owner", () => {
  const lead = as("mauro");
  assert.equal(read(lead, "list_tasks").length, 6);
  assert.deepEqual(
    read(lead, "list_tasks", { owner: "Nana", status: "in-review" }),
    [{ id: "DMO-T02", board: "DMO", title: "feat(db): keep every lamp that was ever counted in the history table", status: "in-review", owner: "Nana", needs: ["DMO-T01"], pr: 12 }],
  );
  assert.deepEqual(read(lead, "list_tasks", { boardId: "B1" }).map((task: any) => task.id), ["B1-T01"]);
  assert.match(callTool(lead, "list_tasks", { owner: "pedro" }).text, /No agent "pedro".*mauro, nana, camilin/);
});

test("the lead creates a board and a task, and the file keeps its shape", () => {
  const lead = as("mauro");
  assert.equal(read(lead, "create_board", { title: "Lamps at night", active: true }).id, "LAN");
  const task = read(lead, "create_task", {
    title: "feat(ui): dim the lamps",
    boardId: "LAN",
    description: "Goal: dim them.",
    files: ["apps/web/app/page.tsx"],
    doneWhen: "verify.sh passes",
    needs: ["DMO-T01"],
  });
  assert.equal(task.id, "LAN-T01");
  const saved = planOf(lead.root);
  assert.deepEqual(Object.keys(saved), ["boards", "tasks"]);
  assert.deepEqual(saved.tasks.at(-1), {
    id: "LAN-T01",
    boardId: "LAN",
    title: "feat(ui): dim the lamps",
    ownerId: null,
    status: "todo",
    needs: ["DMO-T01"],
    prNumber: null,
    description: "Goal: dim them.",
    files: ["apps/web/app/page.tsx"],
    doneWhen: "verify.sh passes",
    note: null,
  });
});

test("the lead changes and assigns a task", () => {
  const lead = as("mauro");
  read(lead, "update_task", { taskId: "DMO-T04", doneWhen: "the lamp is off", needs: [] });
  const said = callTool(lead, "assign_task", { taskId: "DMO-T04", agent: "Nana" });
  assert.equal(said.text, "Assigned DMO-T04 to Nana. They are told to start.");
  assert.deepEqual(
    take(lead.home, "nana").map((letter) => [letter.from, letter.text]),
    [[null, "Mauro assigned you DMO-T04 (feat(ui): switch a lamp off). Pull main and start it. Call get_my_task for the details."]],
  );
  const task = planOf(lead.root).tasks.find((candidate) => candidate.id === "DMO-T04");
  assert.deepEqual(
    { ownerId: task?.ownerId, doneWhen: task?.doneWhen, needs: task?.needs },
    { ownerId: "nana", doneWhen: "the lamp is off", needs: [] },
  );
  assert.match(callTool(lead, "assign_task", { taskId: "DMO-T04", agent: "pedro" }).text, /No agent "pedro"/);
});

test("an agent reads its task and that starts it", () => {
  const root = copyDemo();
  const lead = as("mauro", root);
  callTool(lead, "update_task", { taskId: "DMO-T03", status: "done" });
  callTool(lead, "assign_task", { taskId: "DMO-T04", agent: "camilin" });
  const mine = read(as("camilin", root), "get_my_task");
  assert.deepEqual(
    { id: mine.id, status: mine.status, owner: mine.owner, waitingOn: mine.waitingOn },
    { id: "DMO-T04", status: "in-progress", owner: "Camilin", waitingOn: [] },
  );
  assert.match(mine.rules, /\[DMO-T04\] feat\(ui\): switch a lamp off/);
  assert.equal(planOf(root).tasks.find((task) => task.id === "DMO-T04")?.status, "in-progress");
});

test("an agent sees what its task still waits for", () => {
  assert.deepEqual(read(as("camilin"), "get_my_task").waitingOn, ["DMO-T02"]);
});

test("an agent without a task is told to wait", () => {
  const root = copyDemo();
  callTool(as("mauro", root), "update_task", { taskId: "DMO-T02", status: "done" });
  const said = callTool(as("nana", root), "get_my_task", {});
  assert.equal(said.isError, undefined);
  assert.match(said.text, /no task right now/);
});

test("an agent reports its task, and says why when it is blocked", () => {
  const root = copyDemo();
  const camilin = as("camilin", root);
  assert.match(callTool(camilin, "set_my_status", { status: "blocked" }).text, /Say why/);
  const said = callTool(camilin, "set_my_status", { status: "in-review", note: "ready", prNumber: 13 });
  assert.equal(said.text, "DMO-T03 is now in-review.");
  assert.deepEqual(
    take(camilin.home, "mauro").map((letter) => [letter.from, letter.text]),
    [["camilin", "DMO-T03 sent for review: ready (PR #13)"]],
  );
  const task = planOf(root).tasks.find((candidate) => candidate.id === "DMO-T03");
  assert.deepEqual({ status: task?.status, note: task?.note, prNumber: task?.prNumber }, { status: "in-review", note: "ready", prNumber: 13 });
  callTool(camilin, "set_my_status", { status: "in-progress" });
  assert.deepEqual(take(camilin.home, "mauro"), []);
});

test("an agent writes to another by id, by name or to the lead", () => {
  const nana = as("nana");
  assert.equal(callTool(nana, "send_message", { to: "Camilin", text: " The action is ready. " }).text, "Sent to Camilin.");
  assert.equal(callTool(nana, "send_message", { to: "lead", text: "A question." }).text, "Sent to Mauro.");
  assert.deepEqual(take(nana.home, "camilin").map((letter) => [letter.from, letter.text]), [["nana", "The action is ready."]]);
  assert.deepEqual(take(nana.home, "mauro").map((letter) => letter.text), ["A question."]);
  for (const [input, message] of [
    [{ to: "nana", text: "hi" }, /That is you/],
    [{ to: "pedro", text: "hi" }, /No agent "pedro"/],
    [{ to: "camilin", text: "   " }, /empty/],
  ] as const) {
    const refused = callTool(nana, "send_message", input);
    assert.equal(refused.isError, true);
    assert.match(refused.text, message);
  }
  assert.deepEqual(take(nana.home, "camilin"), []);
});

test("an agent leaves the user something only the user can do", () => {
  const camilin = as("camilin");
  const said = callTool(camilin, "ask_user", { title: "Pick the palette", details: "Choose one of the two in the PR.", waiting: true });
  assert.match(said.text, /^Added to the user's list \(ai[a-z0-9]+\)\. Wait to be told/);
  const [ask] = listAsks(camilin.home);
  assert.deepEqual(
    { fromId: ask.fromId, taskId: ask.taskId, title: ask.title, waiting: ask.waiting, status: ask.status },
    { fromId: "camilin", taskId: "DMO-T03", title: "Pick the palette", waiting: true, status: "open" },
  );
  const lead = as("mauro");
  assert.match(callTool(lead, "ask_user", { title: "Merge order", details: "Merge 12 before 13." }).text, /Keep working/);
  assert.equal(listAsks(lead.home)[0].taskId, null);
  assert.match(callTool(lead, "ask_user", { title: "x", details: " " }).text, /steps in details/);
});

test("a site is never added: who asks is told no, and nothing is kept", () => {
  const nana = as("nana");
  const said = callTool(nana, "request_access", { domain: " docs.example.com ", reason: "to read the docs" });
  assert.equal(said.isError, undefined);
  assert.match(said.text, /^No\. .* docs\.example\.com stays blocked\. Never work around/);
  assert.match(said.text, /call set_my_status with blocked, the site and why\.$/);
  assert.match(callTool(as("mauro"), "request_access", { domain: "x.example", reason: "y" }).text, /tell the user in your reply/);
  assert.deepEqual(listAsks(nana.home), []);
  assert.deepEqual(waiting(nana.home), []);
});

test("what a tool receives is checked before anything changes", () => {
  const lead = as("mauro");
  const cases: [string, Record<string, unknown>, RegExp][] = [
    ["create_task", {}, /title is required/],
    ["create_task", { title: 4 }, /title must be text/],
    ["create_task", { title: "x", files: "a.ts" }, /files must be a list of texts/],
    ["create_task", { title: "x", colour: "red" }, /colour is not a field of create_task/],
    ["update_task", { taskId: "DMO-T01", status: "finished" }, /status must be one of: todo, in-progress/],
    ["create_board", { title: "x", active: "yes" }, /active must be true or false/],
  ];
  for (const [name, input, message] of cases) {
    const result = callTool(lead, name, input);
    assert.equal(result.isError, true);
    assert.match(result.text, message);
  }
  assert.match(callTool(as("nana"), "set_my_status", { status: "in-review", prNumber: 1.5 }).text, /prNumber must be a whole number/);
  assert.equal(planOf(lead.root).tasks.length, 6);
});

test("the plan on disk is read again for every call", () => {
  const lead = as("mauro");
  read(lead, "create_task", { title: "feat: one", boardId: "NXT" });
  const byHand = planOf(lead.root);
  byHand.tasks.push({ ...byHand.tasks[0], id: "NXT-T05", boardId: "NXT" });
  writePlanText(lead.root, JSON.stringify(byHand));
  assert.equal(read(lead, "create_task", { title: "feat: two", boardId: "NXT" }).id, "NXT-T06");
});
