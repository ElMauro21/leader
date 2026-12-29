export const STATUSES = ["todo", "in-progress", "in-review", "blocked", "done"] as const;
export type Status = (typeof STATUSES)[number];

export type Board = { id: string; title: string; status: "active" | "planned"; order: number };

export type Task = {
  id: string;
  boardId: string;
  title: string;
  ownerId: string | null;
  status: Status;
  needs: string[];
  prNumber: number | null;
  description: string;
  files: string[];
  doneWhen: string;
  note: string | null;
};

export type Plan = { boards: Board[]; tasks: Task[] };

export type NewTask = {
  title: string;
  boardId?: string;
  description?: string;
  files?: string[];
  doneWhen?: string;
  needs?: string[];
};

export type TaskChange = Partial<Pick<Task, "title" | "description" | "files" | "doneWhen" | "needs" | "status">>;

export type Report = { status: Status; note?: string; prNumber?: number };

const TITLE_LENGTH = 120;
const NOTE_LENGTH = 300;

function same(a: string, b: string): boolean {
  return a.trim().toLowerCase() === b.trim().toLowerCase();
}

function named(text: string, what: string, length: number): string {
  const clean = text.trim().replace(/\s+/g, " ").slice(0, length);
  if (!clean) throw new Error(`Give the ${what} a title.`);
  return clean;
}

function knownNeeds(plan: Plan, needs: string[]): string[] {
  return needs.map((id) => needTask(plan, id).id);
}

/** A task by its id, in any letter case. */
export function findTask(plan: Plan, id: string): Task | undefined {
  return plan.tasks.find((task) => same(task.id, id));
}

function needTask(plan: Plan, id: string): Task {
  const task = findTask(plan, id);
  if (!task) throw new Error(`No task ${id.trim()}.`);
  return task;
}

/** Adds a board. Its id is the initials of its title, so "Demo board" is DB. */
export function addBoard(plan: Plan, title: string, active: boolean): Board {
  const clean = named(title, "board", 80);
  const initials = clean
    .split(" ")
    .map((word) => word[0])
    .join("")
    .toUpperCase()
    .replace(/[^A-Z0-9]/g, "")
    .slice(0, 3);
  const base = initials || "B";
  let id = base;
  for (let n = 2; plan.boards.some((board) => board.id === id); n++) id = `${base}${n}`;
  const board: Board = { id, title: clean, status: active ? "active" : "planned", order: plan.boards.length };
  plan.boards.push(board);
  return board;
}

function boardFor(plan: Plan, boardId: string | undefined): Board {
  const ids = plan.boards.map((board) => board.id).join(", ");
  if (boardId) {
    const board = plan.boards.find((candidate) => same(candidate.id, boardId));
    if (!board) throw new Error(`No board ${boardId}. Boards: ${ids}.`);
    return board;
  }
  const active = plan.boards.filter((board) => board.status === "active").sort((a, b) => a.order - b.order);
  if (!active[0]) throw new Error(`No board is active. Create one, or name a board: ${ids}.`);
  return active[0];
}

/** Adds a task to a board, or to the first active board. */
export function addTask(plan: Plan, input: NewTask): Task {
  const board = boardFor(plan, input.boardId);
  const title = named(input.title, "task", TITLE_LENGTH);
  const needs = knownNeeds(plan, input.needs ?? []);
  const used = plan.tasks
    .filter((task) => task.boardId === board.id)
    .map((task) => Number(task.id.slice(board.id.length + 2)) || 0);
  const number = Math.max(0, ...used) + 1;
  const task: Task = {
    id: `${board.id}-T${String(number).padStart(2, "0")}`,
    boardId: board.id,
    title,
    ownerId: null,
    status: "todo",
    needs,
    prNumber: null,
    description: input.description ?? "",
    files: input.files ?? [],
    doneWhen: input.doneWhen ?? "",
    note: null,
  };
  plan.tasks.push(task);
  return task;
}

/** Changes the named parts of a task and keeps the rest. */
export function changeTask(plan: Plan, id: string, change: TaskChange): Task {
  const task = needTask(plan, id);
  if (change.title !== undefined) task.title = named(change.title, "task", TITLE_LENGTH);
  if (change.needs !== undefined) task.needs = knownNeeds(plan, change.needs);
  if (change.description !== undefined) task.description = change.description;
  if (change.files !== undefined) task.files = change.files;
  if (change.doneWhen !== undefined) task.doneWhen = change.doneWhen;
  if (change.status !== undefined) task.status = change.status;
  return task;
}

/** Gives a task to an agent. A task that was done starts over. */
export function giveTask(plan: Plan, id: string, agentId: string): Task {
  const task = needTask(plan, id);
  task.ownerId = agentId;
  if (task.status === "done") task.status = "todo";
  return task;
}

/** The task an agent works on: the one in progress, then the next to start, then any not done. */
export function taskOf(plan: Plan, agentId: string): Task | undefined {
  const mine = plan.tasks.filter((task) => task.ownerId === agentId && task.status !== "done");
  return (
    mine.find((task) => task.status === "in-progress") ?? mine.find((task) => task.status === "todo") ?? mine[0]
  );
}

/** Whether an agent has work it can do now. A task in review or blocked waits for someone else. */
export function isBusy(plan: Plan, agentId: string): boolean {
  return plan.tasks.some(
    (task) => task.ownerId === agentId && (task.status === "todo" || task.status === "in-progress"),
  );
}

/** An agent says how its own task goes. */
export function reportTask(plan: Plan, agentId: string, report: Report): Task {
  const task = taskOf(plan, agentId);
  if (!task) throw new Error("You have no task. Ask the lead for one.");
  task.status = report.status;
  task.note = report.note?.trim().slice(0, NOTE_LENGTH) || null;
  if (report.prNumber) task.prNumber = report.prNumber;
  return task;
}
