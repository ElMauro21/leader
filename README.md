# leader

Your team of agents in the terminal: you talk to the lead, the lead hands out the work, and
you watch the board from Neovim.

It reads the same files JSM HQ writes, so any team built for HQ works unchanged: gritbook
and grit.

## Where it stands

| Phase | What | State |
|---|---|---|
| 1 | Neovim view: the lead's terminal and the board, with the agents on it | done |
| 2 | Own engine: gives the agents the team tools, delivers messages, follows the pull requests, starts the agents | done |
| 3 | What you are asked to do, and who is waiting for you, on the board | done |

`leader` and JSM HQ never run a project at the same time. While HQ serves a project, `leader`
only shows it. Quit HQ, open the view, and `leader` takes over: the agents HQ left running
stay as they are.

## Use

```bash
bin/leader sa ~/dev/gritbook      # the view: lead on the left, board on the right
bin/leader board ~/dev/gritbook   # print the board and the agents in the terminal
bin/leader lg ~/dev/gritbook      # lazygit in the project
bin/leader review ~/dev/gritbook  # review a pull request with your team's review-pr
bin/leader up ~/dev/gritbook      # wake the team without the view
bin/leader down ~/dev/gritbook    # send the team home
```

The project defaults to the current folder. A project is a repository with
`.jsmhq/config.json`.

Inside Neovim (nvim-agentic already loads the plugin from `~/dev/leader`, or from
`$LEADER_HOME`):

| How | Opens |
|---|---|
| `<leader>sa` | the team of the current file's project, or of the current folder |
| `:Leader [folder]` | the same, or the project that holds `folder` |

The tab is named `<project> · team`. In another config, add the plugin to the runtime path:

```lua
vim.opt.rtp:prepend(vim.fn.expand("~/dev/leader/nvim"))
```

### Keys on the board

| Key | Does |
|---|---|
| `<CR>` on "Review PR" | opens the review of a pull request over the view |
| `<CR>` on an agent | opens its terminal over the view; on the lead, jumps to its terminal |
| `m` on an agent | picks its model: it is told `/model <name>` |
| `e` on an agent | picks its effort: it is told `/effort <level>` |
| `<CR>` on a task | opens what the lead wrote for it (`q` closes) |
| `i` | goes to the lead's terminal, ready to type |
| `[` `]` | previous and next board |
| `<CR>` under "Pull requests" | reviews that pull request |
| `p` | opens the pull request of the task, or of the line under "Pull requests", in the browser |
| `r` | reads everything again now (it also refreshes by itself every 2 s) |
| `w` | wakes the team again, e.g. after `leader down` |
| `<CR>` under "For you" | opens what an agent asked of you, with a box for your answer |
| `d` under "For you" | you did it: the agent is told and goes on |
| `x` under "For you" | you will not do it: the agent is told to find another way |

Under the agents, one line explains their symbols: `●` working, `○` idle, `◆` needs you,
`✗` ended, `–` off.

### How much of Claude is used

The board's first line says how much of Claude's five hours and of its week is used, and
when each starts again:

```
Claude  5h 15% until 14:30 (1h37m)  week 6% until Fri 09:00 (3d2h)
```

The figure turns amber from 50% and red from 80%.

Claude Code tells this to a status line command and to nothing else. So each agent that runs
on this computer (the lead, usually) gets one in its `.claude/settings.local.json` that
prints nothing and keeps what it is told in `~/.jsmhq/<project>/leader-usage.json`.

- It is written when the agent starts: an agent that was already running shows nothing
  until it is started again (`/exit` in its chat, then `w` on the board).
- The figures are as fresh as that agent's last activity.
- If you have a status line of your own, in `~/.claude/settings.json` or in the agent's
  folder, it is kept and the line is not shown.
- Agents in a sandbox are not asked: they can't write on this computer.

### Reviewing a pull request

The board starts with "Review PR". `<CR>` on it opens a terminal over the view, in the
project's folder, that lists the open pull requests and asks for a number. The number goes
to your team's own `review-pr`, which does the rest as it always has: its checks, Enter to
open the diff in Neovim, and the question to merge when you leave the diff. When it ends it
asks for the next one; Enter alone leaves and the terminal closes.

- `<Esc>` stops typing, so you can read what `review-pr` printed from top to bottom like any
  buffer (`<C-u>`, `<C-d>`, `gg`, `G`, `j`, `k`); `i` types again.
- While the Neovim that shows the diff is open, `<Esc>` and every other key go to it, so it
  works as usual inside the terminal.
- `<C-\><C-l>` goes to the board and the review keeps running: the line says `running`, and
  `<CR>` on it goes back to where you left it.
- Closing the view ends a review that is still running.
- `review-pr` is found on your `PATH`; `LEADER_REVIEW` names another command. Only a number
  ever reaches it.

### Which pull request to review first

Under the agents, "Pull requests" lists the open ones in the order to review them. `<CR>` on
one reviews it; `p` opens it in the browser.

```
Pull requests  <CR> review · p browser
 1  #93  GEM-T11  feat(ui): ask Grit who I want to be         ready
 2  #94  GEM-T08  feat(ui): show the phrase               after #93
 3  #95  GEM-T09  feat(ui): find the last analysis        conflicts
```

| It says | Means |
|---|---|
| `ready` | nothing open has to be merged before it |
| `after #93` | merge #93 first. When there is room it says why |
| `conflicts` | it has conflicts with its base. The engine already told its author |
| `draft` | its author has not finished it |

One goes after another when:

- its description says `Depends on #93`,
- it is built on the other's commits,
- its task needs the other's task on the board, or
- it changes a file that an older one changes too.

The order does not make a conflict disappear. Merging the older one first leaves it on the
newer branch, where its author is told to fix it before you review.

The engine works this out each time it looks at GitHub, every 30 seconds, and keeps it in
`~/.jsmhq/<project>/leader-reviews.json`. The section is not there while nothing is open.
When the engine stops looking, the title says how old the reading is. Thirty open pull
requests are read at most.

### What an agent's line says

```
 ○ Nana  Server and Rules Developer  idle 15m · 2 shells  GEM-T09
```

`· 2 shells` is what Claude Code shows under its own prompt: the commands it left running
in the background, e.g. `verify.sh` or a dev server. An agent that is idle with shells is
waiting for one of them, not done.

### Model and effort

`m` and `e` on an agent's line ask which one, then type the command in that agent's terminal
and say what the agent answered, e.g. `Nana · effort high`. It works while the agent is in
the middle of a turn.

- Nothing is typed when the agent has a menu or a question open, or a line half written at
  its prompt: you are told, and `<CR>` opens its terminal.
- Claude Code saves the choice as the default for new sessions. An agent in a sandbox keeps
  it for itself. An agent that runs on this computer shares its settings with every other
  Claude Code here, yours included.

### What waits for you

Two things can wait for you, and the board shows both:

- **For you** lists what the agents asked of you with `ask_user`: something no agent can
  do or decide, like making a key or choosing between two ways. `!` and `waits` mark an
  agent that can't go on without it. The list is only there while something is open.
  - `<CR>` opens it with a box under it. Write your answer and press `<CR>`: the agent that
    asked reads it and goes on, and the ask is closed. `q` does the same, and only closes
    when the box is empty. `<C-c>` throws away what you wrote.
  - `d` and `x` on the board answer without words: you did it, or you will not.
- **needs you** marks an agent that stopped in the middle of its turn to ask you something
  in its own terminal, e.g. a permission. `<CR>` on it opens its terminal, ready to answer.

### Moving around

The view opens in the lead's terminal, ready to type.

`<CR>` on an agent opens its own terminal over the view, ready to type, at the size you see
it. Its window follows that size, so the end of its chat, its prompt and its menus are
always on screen. `q` or `<C-\><C-l>` puts it away; the agent keeps running.

| Where | Key | Does |
|---|---|---|
| the lead or an agent, typing | `<Esc>` | stops typing. What you wrote stays in its prompt |
| the lead or an agent, typing | `<C-\><C-l>` | goes to the board |
| the lead or an agent, not typing | `i` | types again |
| the lead or an agent, not typing | `<leader><Esc>` | sends it a real escape: to interrupt it, or to close one of its own menus |
| the lead or an agent, not typing | `<C-u>` `<C-d>` | moves a page up or down its conversation. `<PageUp>` and `<PageDown>` do too |
| the lead or an agent, not typing | `gg` `G` | goes to the start of its conversation, or back to the end |
| the lead or an agent, not typing | `k` `j` | moves the cursor; on the first or last line, moves the conversation a line. `5k` moves five |
| the lead or an agent | mouse wheel | moves its conversation, typing or not |
| an agent's terminal, not typing | `q` | puts it away, back to the board |
| the lead or the board, not typing | `sh` `sl` | goes to the pane on that side |
| the lead or the board, not typing | `q` | closes the view. The agents keep running |
| the board | `i` | goes to the lead, typing |

Landing on a terminal never starts typing by itself: press `i`.

### Reading what is above

Claude Code takes the whole screen and scrolls its conversation itself, so neither Neovim
nor tmux holds the lines above: the terminal buffer is only the screen you see. The keys
above ask Claude Code to move, and what you read is its own view of the conversation, with
"Jump to bottom" at the foot while you are up there. `G` goes back to the end; typing does
too.

The wheel needs Neovim's `mouse`. While the cursor is in the lead's or an agent's terminal
the view sets it to `a`, and puts your own value back when the cursor leaves. `wheel =
false` leaves the mouse alone.

An agent no longer receives `<Esc>` while you type, because that key now belongs to Neovim.
`<leader><Esc>` is how it still gets one.

`<S-h>` and `<S-l>` do nothing inside the view, so a pane never swaps its buffer for a file.

`leader sa` makes the view the whole editor, so `q` quits Neovim. `:Leader` inside a session
opens a tab and `q` closes only that tab.

It uses your own Neovim config and nothing else: no VS Code, no extra plugins. It works the
same in WSL2.

## What it reads

| What | Where |
|---|---|
| Team: names, roles, colors, who leads | `<project>/.jsmhq/config.json` |
| Boards and tasks | `<project>/.jsmhq/plan.json` |
| Whether an agent runs, and how long since it last wrote | tmux sessions `hq-<project>-<agent>` (later `leader-<project>-<agent>`) |
| The shells an agent keeps running | the line under the prompt on that session's screen |
| What the agents asked of you | `~/.jsmhq/<project>/action-items.json` |
| Who asks in its own terminal | `~/.jsmhq/<project>/leader-turns.json` |

An agent counts as working when its terminal wrote something in the last 10 seconds.

## Two things about tmux that the tests pin down

- A session is never attached `read-only`. While the last client to attach is read-only,
  tmux refuses `send-keys` from outside with "client is read-only", and that is how a
  message reaches an agent.
- An agent's terminal is never attached with `ignore-size`. Such a client shows the top left
  corner of a bigger window, and Claude Code draws its prompt and its menus on the last
  lines: a menu opened there is never seen, and the agent looks frozen.

## Options

```lua
require("leader").setup({
  tmux = { "tmux" },              -- the tmux command, e.g. { "tmux", "-L", "other" }
  prefixes = { "leader", "hq" },  -- session name prefixes, first match wins
  interval = 2000,                -- ms between refreshes
  working_seconds = 10,
  board_width = 0.42,             -- share of the screen for the right side
  to_board = "<C-\\><C-l>",       -- from a terminal to the board; false to disable
  leave = "<Esc>",                -- stops typing in a terminal; false to disable
  interrupt = "<leader><Esc>",    -- sends a real escape to the lead or the agent; false to disable
  close = "q",                    -- closes the view from any pane; false to disable
  move = { h = "sh", j = "sj", k = "sk", l = "sl" },  -- pane to the left, below, above, right; false to disable
  quiet = { "<S-h>", "<S-l>" },   -- keys that do nothing inside the view
  scroll = { up = "<C-u>", down = "<C-d>", top = "gg", bottom = "G", lines = true },  -- through a conversation; false to disable
  wheel = true,                   -- the mouse wheel moves a conversation; false leaves 'mouse' alone
  agent_size = 0.9,               -- share of the screen an agent's terminal takes
  models = { "opus", "fable", "sonnet", "haiku" },         -- what m offers; false takes the key away
  efforts = { "low", "medium", "high", "xhigh", "max" },   -- what e offers; false takes the key away
  wake = { "~/dev/leader/bin/leader", "up" },  -- starts the team when the view opens; false to start nobody
  settle = { "~/dev/leader/bin/leader" },      -- answers what was asked of you; false to disable d and x
  review = { "~/dev/leader/bin/leader", "review" },  -- behind "Review PR", run in the project's folder; false takes the line away
  homes = "~/.jsmhq",             -- where the engine keeps each project's own files
})
```

## Waking the team

Opening the view wakes the team, like `leader up`:

1. The engine starts in its own tmux session, `leader-<project>-engine`. Closing Neovim
   stops nobody.
2. Every agent without a session gets one, named `hq-<project>-<agent>`, in its own folder
   (`~/.jsmhq/<project>/<agent>`, cloned from the project the first time).
   - `"mode": "local"` in `.jsmhq/config.json`: Claude Code runs on this computer.
   - `"mode": "sandbox"`: it runs inside a Docker sandbox of the same name (`sbx run`), which
     is made the first time with the CPUs and memory of the config, and found again after.
3. What already runs is left alone, so opening the view twice starts nothing twice.
4. An agent whose Claude Code ended while tmux kept its last screen (`✗ ended` on the board,
   e.g. after `/exit` or two `Ctrl-C` by mistake) is started again and goes on with the
   same conversation: the one its last screen names, or the latest of its folder. `w` on
   the board does it at any time.

Before an agent starts, three files are written in its folder, none of them committed: its
role (`.jsmhq-role.md`, from `roleMd` in the config plus the team and the rules), the hooks
that report its turns, and for an agent on this computer the status line that keeps
Claude's usage (`.claude/settings.local.json`; your own hooks and status line are kept) and where the
team tools are (`.claude/hq-mcp.json`).

A sandbox reaches the sites listed for it in `sandbox.allow`, and the engine. Sites missing
from the sandbox are added when it starts; none is ever removed, and an agent cannot ask for
more while it works.

`leader down` ends the sessions, stops the sandboxes (they are kept) and ends the engine.
`wake = false` in `setup()` makes the view start nobody.

Not supported: agents that use Codex, and per-agent environment files.

## The engine

The engine serves the team tools to the agents of one project, on this computer only
(`bin/leader engine [project]` runs it in the foreground). It is TypeScript that Node 24 runs as it is: nothing to install or build.

It takes the place of JSM HQ without the agents noticing:

- the same address (`hqPort` in `.jsmhq/config.json`, or `--port`) and the same token
  (`~/.jsmhq/<project>/agent-token`, or `--home`), so their settings stay as they are;
- the same `.jsmhq/plan.json`, written the same way, so the view shows it as before.

Only one of the two can run for a project. The engine keeps what it knows on disk, not in
memory: the plan in the project, and beside the token the waiting messages, each agent's
turn and what was asked of you (`leader-inbox.json`, `leader-turns.json`,
`action-items.json`, the file HQ used). It can stop and start at any time.

| Tool | For | Does |
|---|---|---|
| `list_workers` | everyone | who is running, their task, who is free |
| `get_status` | everyone | every agent's task and every board's counts |
| `list_tasks` | everyone | tasks by board, status or owner |
| `send_message` | everyone | writes to another agent |
| `ask_user` | everyone | leaves you something only you can do, under "For you" |
| `request_access` | everyone | asks for a site the sandbox blocks. The answer is always no |
| `create_board`, `create_task`, `update_task`, `assign_task` | the lead | plan the work |
| `get_my_task`, `set_my_status` | the others | read their task and say how it goes |

### How a message arrives

A message is one of four things: what an agent sends with `send_message`, the notice that
a task was assigned, the word to the lead that a task is blocked, in review or done, and
your answer to what an agent asked of you.

The hooks of each agent's session, written when it starts, call the engine, and that is how
it knows whether an agent is in the middle of a turn.

- An agent waiting at its prompt gets the message typed into its tmux session, once the
  terminal has been still for 3 seconds. Your own typing counts as movement, so a message
  for the lead waits while you write. A line you left half written for longer gets the
  message added to it.
- A busy agent gets it when its turn ends: its Stop hook is answered with the message, and
  the agent goes on.
- An agent that stopped to ask you something in its terminal gets nothing typed over its
  question. The message waits until you answer it.
- An agent that is off finds it when it comes back.

A message still starts with `[HQ]`, because that is what the agents' instructions tell them
to act on.

### Pull requests

Every 30 seconds the engine lists the project's pull requests with `gh`, as you. A pull
request belongs to the task whose id opens its title, as in `[DMO-T03] feat(ui): show the lamps`.

- Open: its task goes to review and keeps the number.
- Merged: its task is done, and the lead is told to assign what comes next.
- In conflict with main: its author is told, once.

The first look at a project only updates the board. What it has seen is kept in
`leader-prs.json`, beside the token.

### What an agent can't get

A sandbox reaches the sites `.jsmhq/config.json` gives it when it starts, and no other.
Nobody adds one while the agents work: `request_access` answers no and keeps nothing. An
agent that can't finish without a site says so with `set_my_status` blocked, and you decide
whether to add it to the team's file before the next start.

`leader done <project> <ask>` and `leader dismiss <project> <ask>` are what `d` and `x` run.
Both take `--note "..."`, a line the agent reads with the answer.


## Tests

```bash
nvim --clean --headless -l tests/run.lua            # everything
nvim --clean --headless -l tests/run.lua board_spec # one file
(cd engine && npm test)                             # the engine
```

The view tests start their own tmux server on a private socket and invented data
(`tests/fixtures/demo`). They never touch your sessions.

The engine tests work on a copy of the same demo project, in a temporary folder, on a port
of their own, and type into a tmux server of their own.

## Layout

```
bin/leader                  the command
nvim/plugin/leader.lua      :Leader
nvim/lua/leader/project.lua finds a project and reads its team and plan
nvim/lua/leader/board.lua   draws the board and the agents as text (no editor state)
nvim/lua/leader/tmux.lua    which agents run, how to show one, and what its screen says
nvim/lua/leader/view.lua    the tab, its two panes, an agent's terminal, the keys and the refresh
scripts/board.lua           `leader board`
scripts/review.sh           `leader review`: asks for a pull request and hands it to review-pr
engine/src/plan.ts          the rules of boards and tasks (no files, no network)
engine/src/tools.ts         the team tools and who may use each
engine/src/input.ts         checks what a tool receives
engine/src/team.ts          reads the team; store.ts reads and writes the plan and the token
engine/src/inbox.ts         the messages that wait for each agent
engine/src/turns.ts         what the hooks say: who is in the middle of a turn, who asks
engine/src/asks.ts          what the agents asked of you, and your answer
engine/src/deliver.ts       types the waiting messages; tmux.ts is how
engine/src/github.ts        follows the pull requests
engine/src/reviews.ts       puts the open pull requests in the order to review them
engine/src/launch.ts        wakes the team and sends it home
engine/src/cli.ts           `leader up`, `down`, `done` and `dismiss`
engine/src/agentFiles.ts    the role, the hooks and the tools' address in an agent's folder
engine/src/sbx.ts           Docker Sandboxes: which exist and what they may reach
engine/src/mcp.ts           answers the protocol the agents speak
engine/src/server.ts        the HTTP server; main.ts is `leader engine`
tests/                      specs, a small runner and the demo project
```
