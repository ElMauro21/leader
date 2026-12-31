local h = require("helpers")
local board = require("leader.board")
local project = require("leader.project")

local function demo()
  return assert(project.load(h.demo))
end

local function row(lines, text)
  return select(2, h.line_with(lines, text))
end

local SESSIONS = { nana = { age = 2 }, camilin = { age = 400 } }

return {
  { "the current board is the latest one with open tasks", function()
    h.eq("DMO", board.current(demo()).id)
  end },

  { "the current board is the latest one when everything is done", function()
    local loaded = demo()
    for _, task in ipairs(loaded.tasks) do task.status = "done" end
    h.eq("NXT", board.current(loaded).id)
  end },

  { "the header names the project, the board and its progress", function()
    local out = board.render(demo(), { width = 70 })
    h.has(out.lines[1], "demo › Demo board")
    h.has(out.lines[1], "1/5 done")
    h.has(out.lines[2], "board 2 of 3")
  end },

  { "tasks keep the order of the plan and show status, owner and PR", function()
    local out = board.render(demo(), { width = 70 })
    local _, first = h.line_with(out.lines, "DMO-T01")
    local review, second = h.line_with(out.lines, "DMO-T02")
    h.eq(first + 1, second)
    h.has(out.lines[first], "✓")
    h.has(review, "◐")
    h.has(review, "nana")
    h.has(review, "#12")
    h.has(h.line_with(out.lines, "DMO-T03"), "▶")
    h.has(h.line_with(out.lines, "DMO-T04"), "·")
    h.has(h.line_with(out.lines, "DMO-T05"), "✗")
  end },

  { "a task of another board is not listed", function()
    local out = board.render(demo(), { width = 70 })
    for _, line in ipairs(out.lines) do h.lacks(line, "B1-T01") end
  end },

  { "a board can be chosen, and an unknown one falls back to the current", function()
    h.has(board.render(demo(), { width = 70, board_id = "B1" }).lines[1], "Backlog")
    h.has(board.render(demo(), { width = 70, board_id = "NOPE" }).lines[1], "Demo board")
  end },

  { "agents show whether they work, wait or are off, and their task", function()
    local out = board.render(demo(), { width = 70, sessions = SESSIONS })
    local nana = h.line_with(out.lines, "Nana")
    h.has(nana, "●")
    h.has(nana, "working")
    h.has(nana, "DMO-T02")
    local camilin = h.line_with(out.lines, "Camilin")
    h.has(camilin, "○")
    h.has(camilin, "idle 6m")
    h.has(camilin, "DMO-T03")
    local mauro = h.line_with(out.lines, "Mauro")
    h.has(mauro, "–")
    h.has(mauro, "off")
  end },

  { "what the agents ask of me is listed above them, with the keys that answer", function()
    local asks = {
      { id = "ai2", from = "nana", task = "DMO-T02", title = "Put the test key in .env", details = "x", waiting = true },
      { id = "ai3", from = "camilin", title = "Pick the palette", details = "y", waiting = false },
    }
    local out = board.render(demo(), { width = 70, sessions = SESSIONS, asks = asks })
    local title, top = h.line_with(out.lines, "For you")
    h.has(title, "d done")
    h.has(title, "x not doing")
    local first = out.lines[top + 1]
    h.has(first, "!")
    h.has(first, "Nana")
    h.has(first, "Put the test key in .env")
    h.has(first, "waits")
    h.eq({ kind = "ask", id = "ai2" }, out.items[top + 1])
    h.has(out.lines[top + 2], "Camilin")
    h.lacks(out.lines[top + 2], "waits")
    h.eq({ kind = "ask", id = "ai3" }, out.items[top + 2])
    local _, agents = h.line_with(out.lines, "Agents")
    h.truthy(top < agents, "it comes before the agents")
    for _, line in ipairs(out.lines) do
      h.truthy(vim.fn.strdisplaywidth(line) <= 70, "no line is wider than the board")
    end
  end },

  { "with nothing asked of me there is no such list", function()
    for _, line in ipairs(board.render(demo(), { width = 70, sessions = SESSIONS, asks = {} }).lines) do
      h.lacks(line, "For you")
    end
  end },

  { "an agent that asks in its terminal says it needs me", function()
    local out = board.render(demo(), { width = 70, sessions = SESSIONS, asking = { nana = "permission", mauro = "gone" } })
    local nana = h.line_with(out.lines, "Nana")
    h.has(nana, "◆")
    h.has(nana, "needs you")
    h.has(nana, "DMO-T02")
    h.has(h.line_with(out.lines, "Mauro"), "off")
    h.has(h.line_with(out.lines, "● working"), "◆ needs you")
  end },

  { "what was asked of me can be read whole", function()
    local needs = { asks = { { id = "ai2", from = "nana", task = "DMO-T02", title = "Put the test key", details = "Open .env\nAdd LAMP_KEY", waiting = true } } }
    local lines = board.ask_detail(demo(), needs, "ai2")
    h.eq("Put the test key", lines[1])
    h.has(lines[2], "Nana")
    h.has(lines[2], "DMO-T02")
    h.has(lines[2], "waits for it")
    h.has(table.concat(lines, "\n"), "  Add LAMP_KEY")
    h.eq(nil, board.ask_detail(demo(), needs, "ai9"))
  end },

  { "an agent that keeps shells running says how many, idle or not", function()
    local out = board.render(demo(), { width = 80, sessions = SESSIONS, shells = { nana = 1, camilin = 2, mauro = 3 } })
    h.has(h.line_with(out.lines, "Nana"), "working · 1 shell ")
    h.has(h.line_with(out.lines, "Camilin"), "idle 6m · 2 shells")
    h.lacks(h.line_with(out.lines, "Mauro"), "shell")
  end },

  { "an agent without shells says nothing about them", function()
    local out = board.render(demo(), { width = 80, sessions = SESSIONS, shells = { nana = 0 } })
    h.lacks(h.line_with(out.lines, "Nana"), "shell")
    h.lacks(h.line_with(out.lines, "Camilin"), "shell")
  end },

  { "shells keep the tasks in one column and the lines inside the window", function()
    local out = board.render(demo(), { width = 44, sessions = SESSIONS, shells = { camilin = 2 } })
    local nana, camilin = h.line_with(out.lines, "Nana"), h.line_with(out.lines, "Camilin")
    h.eq(vim.fn.strdisplaywidth(nana:sub(1, nana:find("DMO-T02", 1, true) - 1)), vim.fn.strdisplaywidth(camilin:sub(1, camilin:find("DMO-T03", 1, true) - 1)))
    for _, line in ipairs(out.lines) do
      h.truthy(vim.fn.strdisplaywidth(line) <= 44, ("too wide (%d): %s"):format(vim.fn.strdisplaywidth(line), line))
    end
  end },

  { "an agent whose session ended says so, and how to bring it back", function()
    local sessions = { mauro = { age = 900, ended = true }, nana = { age = 2 } }
    local out = board.render(demo(), { width = 80, sessions = sessions, shells = { mauro = 2 }, asking = { mauro = "x" } })
    local mauro = h.line_with(out.lines, "Mauro")
    h.has(mauro, "✗")
    h.has(mauro, "ended")
    h.lacks(mauro, "idle")
    h.lacks(mauro, "shell")
    h.has(h.line_with(out.lines, "● working"), "✗ ended, w wakes")
    h.eq("ended", board.state({ age = 1, ended = true }, 10, true))
  end },

  { "the agents' title says what can be done on an agent", function()
    local out = board.render(demo(), { width = 70, sessions = SESSIONS })
    local title, number = h.line_with(out.lines, "Agents")
    h.has(title, "<CR> terminal · m model · e effort")
    h.eq(nil, out.items[number])
  end },

  { "the agents' symbols are explained in one line", function()
    local out = board.render(demo(), { width = 70, sessions = SESSIONS })
    local legend, number = h.line_with(out.lines, "● working")
    h.has(legend, "○ idle")
    h.has(legend, "– off")
    h.eq(nil, out.items[number])
    local _, last_agent = h.line_with(out.lines, "Camilin")
    h.truthy(number > last_agent, "the legend comes after the agents")
  end },

  { "every task and agent line knows what it shows", function()
    local out = board.render(demo(), { width = 70, sessions = SESSIONS })
    local _, task = h.line_with(out.lines, "DMO-T03")
    local _, agent = h.line_with(out.lines, "Nana")
    h.eq({ kind = "task", id = "DMO-T03" }, out.items[task])
    h.eq({ kind = "agent", id = "nana" }, out.items[agent])
  end },

  { "no line is wider than the window and long titles are cut", function()
    local out = board.render(demo(), { width = 44, sessions = SESSIONS })
    for _, line in ipairs(out.lines) do
      h.truthy(vim.fn.strdisplaywidth(line) <= 44, ("too wide (%d): %s"):format(vim.fn.strdisplaywidth(line), line))
    end
    local long = h.line_with(out.lines, "DMO-T02")
    h.has(long, "…")
    h.has(long, "#12")
  end },

  { "highlights stay inside their line", function()
    local out = board.render(demo(), { width = 60, sessions = SESSIONS })
    h.truthy(#out.marks > 0, "there are highlights")
    for _, mark in ipairs(out.marks) do
      local line = out.lines[mark.row + 1]
      h.truthy(line and mark.col >= 0 and mark.end_col <= #line and mark.col < mark.end_col, vim.inspect(mark))
    end
  end },

  { "a project without a plan says so", function()
    local loaded = demo()
    loaded.boards, loaded.tasks = {}, {}
    local out = board.render(loaded, { width = 60 })
    h.line_with(out.lines, "No board yet")
    h.line_with(out.lines, "Mauro")
  end },

  { "next and previous board wrap around", function()
    local loaded = demo()
    h.eq("NXT", board.step(loaded, "DMO", 1).id)
    h.eq("B1", board.step(loaded, "NXT", 1).id)
    h.eq("NXT", board.step(loaded, "B1", -1).id)
  end },

  { "durations are short", function()
    h.eq("5s", board.duration(5))
    h.eq("6m", board.duration(400))
    h.eq("1h", board.duration(5746))
    h.eq("2d", board.duration(200000))
  end },

  { "the review of a pull request comes first, only when asked for, and says when one runs", function()
    local plain = board.render(demo(), { width = 60 })
    h.eq("board", plain.items[1].kind)
    local idle = board.render(demo(), { width = 60, review = "idle" })
    h.has(idle.lines[1], "Review PR")
    h.has(idle.lines[1], "<CR> picks one")
    h.eq("review", idle.items[1].kind)
    h.eq("", idle.lines[2])
    h.eq("board", idle.items[3].kind)
    h.eq(#plain.lines + 2, #idle.lines)
    local running = board.render(demo(), { width = 60, review = "running" })
    h.has(running.lines[1], "running · <CR> returns")
  end },

  { "the pull requests to review come under the agents, in order, each with its state", function()
    local reviews = {
      { number = 93, title = "[GEM-T11] feat(ui): ask Grit who I want to be", task = "GEM-T11", state = "ready", after = {} },
      { number = 94, title = "[GEM-T08] feat(ui): show the phrase", task = "GEM-T08", state = "wait", after = { { number = 93, why = "shares 2 files" }, { number = 90, why = "depends on it" } } },
      { number = 95, title = "[GEM-T09] feat(ui): later", task = "GEM-T09", state = "conflict", after = {} },
      { number = 101, title = "chore: no task here", state = "draft", after = {} },
    }
    local out = board.render(demo(), { width = 90, reviews = reviews })
    local head = row(out.lines, "Pull requests")
    h.truthy(head > row(out.lines, "Agents"), "under the agents")
    h.has(out.lines[head], "<CR> review · p browser")
    h.lacks(out.lines[head], "ago")
    h.has(out.lines[head + 1], " 1  #93   GEM-T11  feat(ui): ask Grit who I want to be")
    h.has(out.lines[head + 1], "ready")
    h.lacks(out.lines[head + 1], "[GEM-T11]")
    h.has(out.lines[head + 2], "after #93: shares 2 files +1")
    h.has(out.lines[head + 3], "conflicts")
    h.has(out.lines[head + 4], " 4  #101")
    h.has(out.lines[head + 4], "draft")
    h.eq({ kind = "pr", id = 94 }, out.items[head + 2])
    h.eq(nil, out.items[head])
  end },

  { "a narrow board keeps the order and drops the reason", function()
    local reviews = { { number = 94, title = "[GEM-T08] feat(ui): show the phrase", task = "GEM-T08", state = "wait", after = { { number = 93, why = "shares 2 files" } } } }
    local out = board.render(demo(), { width = 40, reviews = reviews })
    local row = out.lines[row(out.lines, "#94")]
    h.has(row, "after #93")
    h.lacks(row, "shares")
    h.truthy(vim.fn.strdisplaywidth(row) <= 40, "it fits: " .. row)
  end },

  { "without pull requests there is no such section, and an old reading says its age", function()
    for _, line in ipairs(board.render(demo(), { width = 60 }).lines) do
      h.lacks(line, "Pull requests")
    end
    for _, line in ipairs(board.render(demo(), { width = 60, reviews = {} }).lines) do
      h.lacks(line, "Pull requests")
    end
    local reviews = { { number = 93, title = "feat: a", state = "ready", after = {} } }
    local fresh = board.render(demo(), { width = 70, reviews = reviews, reviews_age = 30 })
    h.lacks(fresh.lines[row(fresh.lines, "Pull requests")], "ago")
    local old = board.render(demo(), { width = 70, reviews = reviews, reviews_age = 400 })
    h.has(old.lines[row(old.lines, "Pull requests")], "read 6m ago")
  end },

  { "Claude's usage comes first: how much is used and when each window starts again", function()
    local now = os.time({ year = 2026, month = 12, day = 29, hour = 12, min = 53 })
    local usage = { session = { used = 15, resets_at = now + 97 * 60 }, week = { used = 6.4, resets_at = now + 3 * 86400 + 2 * 3600 } }
    local out = board.render(demo(), { width = 70, usage = usage, now = now, review = "idle" })
    h.eq("Claude  5h 15% until 14:30 (1h37m)  week 6% until Fri 14:53 (3d2h)", out.lines[1])
    h.eq("", out.lines[2])
    h.has(out.lines[3], "Review PR")
    h.eq(nil, out.items[1])
    h.eq("board", board.render(demo(), { width = 70 }).items[1].kind)
  end },

  { "a window that already started again says nothing is used, and high usage is marked", function()
    local now = 1800000000
    local text = function(chunks) return table.concat(vim.tbl_map(function(chunk) return chunk[1] end, chunks)) end
    h.eq("Claude  5h 0%  week 91% until " .. os.date("%H:%M", now + 600) .. " (10m)",
      text(board.usage({ session = { used = 70, resets_at = now - 5 }, week = { used = 91, resets_at = now + 600 } }, now)))
    local chunks = board.usage({ session = { used = 85 }, week = { used = 55 } }, now)
    h.eq("LeaderBlocked", chunks[3][2])
    h.eq("LeaderReview", chunks[5][2])
    h.eq("Claude  week 3%", text(board.usage({ week = { used = 3 } }, now)))
  end },

  { "the task detail lists what the lead wrote", function()
    local lines = board.detail(demo(), "DMO-T02")
    h.line_with(lines, "DMO-T02")
    h.line_with(lines, "in-review")
    h.line_with(lines, "#12")
    h.line_with(lines, "DMO-T01")
    h.line_with(lines, "apps/web/prisma/schema.prisma")
    h.line_with(lines, "Goal: keep the history.")
  end },
}
