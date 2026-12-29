# leader

Your team of agents in the terminal: you talk to the lead, the lead hands out the work, and
you watch the board and the agents from Neovim.

It reads the same files JSM HQ writes, so any team built for HQ works unchanged: gritbook
and grit.

## Where it stands

| Phase | What | State |
|---|---|---|
| 1 | Neovim view: the lead's terminal, the board, the agents live. Reads only. | done |
| 2 | Own engine: gives the agents the team tools, delivers messages, starts the agents | tools done; messages and starting not yet |
| 3 | Pull requests, permissions, questions and `review-pr` from the board | not started |

Until phase 2 is whole, JSM HQ still starts the agents and delivers their messages.

## Use

```bash
bin/leader sa ~/dev/gritbook      # the view: lead on the left, board and one agent on the right
bin/leader board ~/dev/gritbook   # print the board and the agents in the terminal
bin/leader lg ~/dev/gritbook      # lazygit in the project
bin/leader engine ~/dev/gritbook  # serve the team tools, in place of JSM HQ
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
| `<CR>` on an agent | shows that agent below; on the lead, jumps to its terminal |
| `<CR>` on a task | opens what the lead wrote for it (`q` closes) |
| `i` | goes to the lead's terminal, ready to type |
| `[` `]` | previous and next board |
| `p` | opens the task's pull request in the browser |
| `r` | reads everything again now (it also refreshes by itself every 2 s) |

Under the agents, one line explains their symbols: `●` working, `○` idle, `–` off.

### Moving around

You type only in the lead's terminal. The view opens there, ready to type.

| Where | Key | Does |
|---|---|---|
| the lead, typing | `<Esc>` | stops typing. What you wrote stays in the lead's prompt |
| the lead, typing | `<C-\><C-l>` | goes to the board |
| the lead, not typing | `i` | types again |
| the lead, not typing | `<leader><Esc>` | sends a real escape to the lead, to interrupt it |
| any pane, not typing | `sh` `sj` `sk` `sl` | goes to the pane on that side |
| any pane, not typing | `q` | closes the view. The agents keep running |
| the board | `i` | goes to the lead, typing |

Landing on the lead never starts typing by itself: press `i`.

The lead no longer receives `<Esc>` while you type, because that key now belongs to Neovim.
`<leader><Esc>` is how it still gets one.

`<S-h>` and `<S-l>` do nothing inside the view, so a pane never swaps its buffer for a file.
The agent pane is view only: it drops out of terminal mode by itself.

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

An agent counts as working when its terminal wrote something in the last 10 seconds.

## Two things about tmux that the tests pin down

- An agent is watched with `attach -f ignore-size`, never `read-only`. While the last client
  to attach is read-only, tmux refuses `send-keys` from outside with "client is read-only",
  and that is how HQ delivers a message to an agent.
- `ignore-size` keeps the watcher from resizing the agent's own window.

## Options

```lua
require("leader").setup({
  tmux = { "tmux" },              -- the tmux command, e.g. { "tmux", "-L", "other" }
  prefixes = { "leader", "hq" },  -- session name prefixes, first match wins
  interval = 2000,                -- ms between refreshes
  working_seconds = 10,
  board_width = 0.42,             -- share of the screen for the right side
  to_board = "<C-\\><C-l>",       -- from the lead's terminal to the board; false to disable
  leave = "<Esc>",                -- stops typing in the lead's terminal; false to disable
  interrupt = "<leader><Esc>",    -- sends a real escape to the lead; false to disable
  close = "q",                    -- closes the view from any pane; false to disable
  move = { h = "sh", j = "sj", k = "sk", l = "sl" },  -- pane to the left, below, above, right; false to disable
  quiet = { "<S-h>", "<S-l>" },   -- keys that do nothing inside the view
})
```

## The engine

`bin/leader engine [project]` serves the team tools to the agents of one project, on this
computer only. It is TypeScript that Node 24 runs as it is: nothing to install or build.

It takes the place of JSM HQ without the agents noticing:

- the same address (`hqPort` in `.jsmhq/config.json`, or `--port`) and the same token
  (`~/.jsmhq/<project>/agent-token`, or `--home`), so their settings stay as they are;
- the same `.jsmhq/plan.json`, written the same way, so the view shows it as before.

Only one of the two can run for a project. The engine keeps nothing in memory: it reads the
team and the plan again for every call, so it can stop and start at any time.

| Tool | For | Does |
|---|---|---|
| `list_workers` | everyone | who is running, their task, who is free |
| `get_status` | everyone | every agent's task and every board's counts |
| `list_tasks` | everyone | tasks by board, status or owner |
| `create_board`, `create_task`, `update_task`, `assign_task` | the lead | plan the work |
| `get_my_task`, `set_my_status` | the others | read their task and say how it goes |

Not yet: `send_message`, telling an agent it has a task, telling the lead a task is ready,
and starting the agents.

## Tests

```bash
nvim --clean --headless -l tests/run.lua            # everything
nvim --clean --headless -l tests/run.lua board_spec # one file
(cd engine && npm test)                             # the engine
```

The view tests start their own tmux server on a private socket and invented data
(`tests/fixtures/demo`). They never touch your sessions.

The engine tests work on a copy of the same demo project, in a temporary folder, and on a
port of their own.

## Layout

```
bin/leader                  the command
nvim/plugin/leader.lua      :Leader
nvim/lua/leader/project.lua finds a project and reads its team and plan
nvim/lua/leader/board.lua   draws the board and the agents as text (no editor state)
nvim/lua/leader/tmux.lua    which agents run, and how to show one
nvim/lua/leader/view.lua    the tab, its three panes, the keys and the refresh
scripts/board.lua           `leader board`
engine/src/plan.ts          the rules of boards and tasks (no files, no network)
engine/src/tools.ts         the team tools and who may use each
engine/src/input.ts         checks what a tool receives
engine/src/team.ts          reads the team; store.ts reads and writes the plan and the token
engine/src/mcp.ts           answers the protocol the agents speak
engine/src/server.ts        the HTTP server; main.ts is `leader engine`
tests/                      specs, a small runner and the demo project
```
