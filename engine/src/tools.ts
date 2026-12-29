import { addAsk } from "./asks.ts";
import { post } from "./inbox.ts";
import { checkInput, schemaOf, type Input, type Shape } from "./input.ts";
import {
  addBoard,
  addTask,
  changeTask,
  findTask,
  giveTask,
  isBusy,
  reportTask,
  STATUSES,
  taskOf,
  type NewTask,
  type Plan,
  type Report,
  type Status,
  type Task,
  type TaskChange,
} from "./plan.ts";
import { readPlan, writePlan } from "./store.ts";
import { findAgent, isRunning, type Agent, type Team } from "./team.ts";

export type Context = {
  root: string;
  home: string;
  team: Team;
  me: Agent;
  sessions: () => { has(name: string): boolean };
};

export type ToolResult = { text: string; isError?: true };

type Tool = {
  name: string;
  description: string;
  for: "everyone" | "lead" | "workers";
  takes: Shape;
  run: (context: Context, input: Input) => unknown;
};

const REPORTS = ["in-progress", "blocked", "in-review", "done"] as const;

const TOLD_TO_LEAD: Partial<Record<Status, string>> = {
  blocked: "is blocked",
  "in-review": "sent for review",
  done: "finished",
};

const COUNTED: [string, Status][] = [
  ["todo", "todo"],
  ["inProgress", "in-progress"],
  ["inReview", "in-review"],
  ["blocked", "blocked"],
  ["done", "done"],
];

function ownerName(team: Team, task: Task): string | null {
  return team.agents.find((agent) => agent.id === task.ownerId)?.name ?? task.ownerId;
}

function change(context: Context, edit: (plan: Plan) => unknown): unknown {
  const plan = readPlan(context.root);
  const result = edit(plan);
  writePlan(context.root, plan);
  return result;
}

const TASK_FIELDS: Shape = {
  description: { type: "text", description: "What to build and why" },
  files: { type: "texts", description: "The only files or folders this task may edit" },
  doneWhen: { type: "text", description: "How to know it is finished" },
  needs: { type: "texts", description: "Ids of the tasks that must be done first" },
};

const TOOLS: Tool[] = [
  {
    name: "list_workers",
    description: "The team: who each agent is, whether it is running, its task, and whether it is free for a new one.",
    for: "everyone",
    takes: {},
    run: ({ root, team, me, sessions }) => {
      const plan = readPlan(root);
      const running = sessions();
      return team.agents.map((agent) => {
        const up = isRunning(team, agent.id, running);
        return {
          id: agent.id,
          name: agent.name,
          role: agent.role,
          lead: agent.isLead,
          you: agent.id === me.id,
          running: up,
          task: taskOf(plan, agent.id)?.id ?? null,
          free: up && !agent.isLead && !isBusy(plan, agent.id),
        };
      });
    },
  },
  {
    name: "get_status",
    description: "Every agent with its task, and every board with how many tasks it has in each status.",
    for: "everyone",
    takes: {},
    run: ({ root, team, sessions }) => {
      const plan = readPlan(root);
      const running = sessions();
      return {
        agents: team.agents.map((agent) => ({
          id: agent.id,
          name: agent.name,
          running: isRunning(team, agent.id, running),
          task: taskOf(plan, agent.id)?.id ?? null,
        })),
        boards: [...plan.boards]
          .sort((a, b) => a.order - b.order)
          .map((board) => {
            const tasks = plan.tasks.filter((task) => task.boardId === board.id);
            const counts = COUNTED.map(([name, status]) => [name, tasks.filter((t) => t.status === status).length]);
            return { id: board.id, title: board.title, status: board.status, ...Object.fromEntries(counts) };
          }),
      };
    },
  },
  {
    name: "list_tasks",
    description: "The tasks, all of them or only those of a board, a status or an owner.",
    for: "everyone",
    takes: {
      boardId: { type: "text", description: "Board id, e.g. DMO" },
      status: { type: "text", oneOf: STATUSES },
      owner: { type: "text", description: "Agent id or name" },
    },
    run: ({ root, team }, input) => {
      const { boardId, status, owner } = input as { boardId?: string; status?: Status; owner?: string };
      const ownerId = owner === undefined ? undefined : findAgent(team, owner).id;
      return readPlan(root)
        .tasks.filter((task) => boardId === undefined || task.boardId.toLowerCase() === boardId.trim().toLowerCase())
        .filter((task) => status === undefined || task.status === status)
        .filter((task) => ownerId === undefined || task.ownerId === ownerId)
        .map((task) => ({
          id: task.id,
          board: task.boardId,
          title: task.title,
          status: task.status,
          owner: ownerName(team, task),
          needs: task.needs,
          pr: task.prNumber,
        }));
    },
  },
  {
    name: "send_message",
    description: "Write to another agent. It reads it right away if it is idle, or when its turn ends.",
    for: "everyone",
    takes: {
      to: { type: "text", required: true, description: 'Agent id or name, or "lead"' },
      text: { type: "text", required: true },
    },
    run: (context, input) => {
      const { to, text } = input as { to: string; text: string };
      const reader = findAgent(context.team, to);
      if (reader.id === context.me.id) throw new Error("That is you.");
      post(context.home, reader.id, { from: context.me.id, text });
      return `Sent to ${reader.name}.`;
    },
  },
  {
    name: "ask_user",
    description:
      "Ask the user to do something no agent can: make an account or a key, change a setting somewhere, put a value in a file of theirs. It goes to their list on the board, and you are told when they did it. Never write a secret value: name the variable.",
    for: "everyone",
    takes: {
      title: { type: "text", required: true, description: "What to do, in a few words" },
      details: { type: "text", required: true, description: "The exact steps: where, what, which name. No secret values" },
      waiting: { type: "flag", description: "True if you can't go on without it" },
    },
    run: (context, input) => {
      const { title, details, waiting } = input as { title: string; details: string; waiting?: boolean };
      const taskId = taskOf(readPlan(context.root), context.me.id)?.id ?? null;
      const ask = addAsk(context.home, { fromId: context.me.id, taskId, title, details, waiting: waiting === true });
      const next = ask.waiting ? "Wait to be told, or work on something else meanwhile." : "Keep working: you are told when it is done.";
      return `Added to the user's list (${ask.id}). ${next}`;
    },
  },
  {
    name: "request_access",
    description:
      "Ask for a site your sandbox blocks. The user decided that no site is added while agents work, so the answer is always no: call it only to have that confirmed.",
    for: "everyone",
    takes: {
      domain: { type: "text", required: true, description: "The host, e.g. docs.example.com" },
      reason: { type: "text", required: true, description: "Why you need it" },
    },
    run: (context, input) => {
      const { domain } = input as { domain: string };
      const next = context.me.isLead
        ? "tell the user in your reply which site and why"
        : "call set_my_status with blocked, the site and why";
      return `No. The user decided that no site is added while agents work, so ${domain.trim()} stays blocked. Never work around a blocked site. Go on with what you can reach; if you can't finish without it, ${next}.`;
    },
  },
  {
    name: "create_board",
    description: "Create a board: a phase or an area of work.",
    for: "lead",
    takes: {
      title: { type: "text", required: true },
      active: { type: "flag", description: "Agents only work on active boards" },
    },
    run: (context, input) => {
      const { title, active } = input as { title: string; active?: boolean };
      return change(context, (plan) => addBoard(plan, title, active === true));
    },
  },
  {
    name: "create_task",
    description: "Add a task. Keep it small: one task is one branch and one pull request.",
    for: "lead",
    takes: {
      title: { type: "text", required: true },
      boardId: { type: "text", description: "Defaults to the first active board" },
      ...TASK_FIELDS,
    },
    run: (context, input) => change(context, (plan) => addTask(plan, input as NewTask)),
  },
  {
    name: "update_task",
    description: "Change a task's text, what it needs, or its status.",
    for: "lead",
    takes: {
      taskId: { type: "text", required: true },
      title: { type: "text" },
      ...TASK_FIELDS,
      status: { type: "text", oneOf: STATUSES },
    },
    run: (context, input) => {
      const { taskId, ...rest } = input as { taskId: string } & TaskChange;
      return change(context, (plan) => changeTask(plan, taskId, rest));
    },
  },
  {
    name: "assign_task",
    description: "Give a task to an agent. It is told to start: right away if it is idle, or when its turn ends.",
    for: "lead",
    takes: {
      taskId: { type: "text", required: true },
      agent: { type: "text", required: true, description: "Agent id or name" },
    },
    run: (context, input) => {
      const { taskId, agent } = input as { taskId: string; agent: string };
      const owner = findAgent(context.team, agent);
      const task = change(context, (plan) => giveTask(plan, taskId, owner.id)) as Task;
      const told = `${context.me.name} assigned you ${task.id} (${task.title}). Pull main and start it. Call get_my_task for the details.`;
      post(context.home, owner.id, { from: null, text: told });
      return `Assigned ${task.id} to ${owner.name}. They are told to start.`;
    },
  },
  {
    name: "get_my_task",
    description: "Your task: what to build, the files you may edit, when it is done and what it waits for. Reading it starts it.",
    for: "workers",
    takes: {},
    run: (context) => {
      const plan = readPlan(context.root);
      const task = taskOf(plan, context.me.id);
      if (!task) return "You have no task right now. Wait for the lead.";
      if (task.status === "todo") {
        task.status = "in-progress";
        writePlan(context.root, plan);
      }
      return {
        ...task,
        owner: ownerName(context.team, task),
        waitingOn: task.needs.filter((id) => findTask(plan, id)?.status !== "done"),
        rules: `Work only on this task, on its own branch, and edit only the files it lists. Title the pull request "[${task.id}] ${task.title}". When it is open, call set_my_status with in-review and its number.`,
      };
    },
  },
  {
    name: "set_my_status",
    description: "Say how your task goes: in-progress, blocked (say why), in-review (the pull request is open) or done. The lead is told.",
    for: "workers",
    takes: {
      status: { type: "text", required: true, oneOf: REPORTS },
      note: { type: "text", description: "Why you are blocked, or a short summary" },
      prNumber: { type: "number", description: "The number of the pull request" },
    },
    run: (context, input) => {
      const report = input as Report;
      if (report.status === "blocked" && !report.note?.trim()) throw new Error("Say why you are blocked, in note.");
      const task = change(context, (plan) => reportTask(plan, context.me.id, report)) as Task;
      const lead = context.team.agents.find((agent) => agent.isLead);
      const words = TOLD_TO_LEAD[task.status];
      if (lead && words) {
        const why = task.note ? `: ${task.note}` : "";
        const pr = report.prNumber ? ` (PR #${report.prNumber})` : "";
        post(context.home, lead.id, { from: context.me.id, text: `${task.id} ${words}${why}${pr}` });
      }
      return `${task.id} is now ${task.status}.`;
    },
  },
];

function mayUse(tool: Tool, agent: Agent): boolean {
  return tool.for === "everyone" || (tool.for === "lead") === agent.isLead;
}

/** The tools an agent is offered, as a client lists them. */
export function toolsFor(agent: Agent): { name: string; description: string; inputSchema: object }[] {
  return TOOLS.filter((tool) => mayUse(tool, agent)).map((tool) => ({
    name: tool.name,
    description: tool.description,
    inputSchema: schemaOf(tool.takes),
  }));
}

/** Runs a tool for an agent. What goes wrong comes back as text the agent can act on. */
export function callTool(context: Context, name: string, input: Input): ToolResult {
  try {
    const tool = TOOLS.find((candidate) => candidate.name === name);
    if (!tool) throw new Error(`No tool ${name}.`);
    if (!mayUse(tool, context.me)) {
      throw new Error(tool.for === "lead" ? "Only the lead can do this. Ask the lead with send_message." : "The lead has no task of its own.");
    }
    const given = Object.fromEntries(Object.entries(input).filter(([, value]) => value !== null));
    checkInput(tool.name, tool.takes, given);
    const result = tool.run(context, given);
    return { text: typeof result === "string" ? result : JSON.stringify(result, null, 2) };
  } catch (error) {
    return { text: error instanceof Error ? error.message : String(error), isError: true };
  }
}
