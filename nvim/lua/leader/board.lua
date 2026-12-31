local M = {}

local TASK = {
  done = { icon = "✓", hl = "LeaderDone" },
  ["in-review"] = { icon = "◐", hl = "LeaderReview" },
  ["in-progress"] = { icon = "▶", hl = "LeaderProgress" },
  blocked = { icon = "✗", hl = "LeaderBlocked" },
  todo = { icon = "·", hl = "LeaderTodo" },
}

local AGENT = {
  working = { icon = "●", hl = "LeaderWorking" },
  idle = { icon = "○", hl = "LeaderIdle" },
  off = { icon = "–", hl = "LeaderOff" },
  asking = { icon = "◆", hl = "LeaderBlocked", label = "needs you" },
  ended = { icon = "✗", hl = "LeaderBlocked" },
}

local TASK_PRIORITY = { "in-progress", "blocked", "in-review" }
local LEGEND = "● working · ○ idle · ◆ needs you · ✗ ended, w wakes · – off"
local ASK_KEYS = "<CR> answer · d done · x not doing"
local WAITS = "  waits"
local AGENT_KEYS = "<CR> terminal · m model · e effort"
local REVIEW = { idle = "<CR> picks one", running = "running · <CR> returns" }
local REVIEW_TITLE = "▸ Review PR"
local PR_KEYS = "<CR> review · p browser"
local PR = {
  ready = { hl = "LeaderDone", label = "ready" },
  wait = { hl = "LeaderReview" },
  conflict = { hl = "LeaderBlocked", label = "conflicts" },
  draft = { hl = "LeaderTodo", label = "draft" },
}
local STALE_SECONDS = 120
local USAGE = { { key = "session", label = "5h" }, { key = "week", label = "week" } }
local DAY_SECONDS = 86400
local KEYS = "<CR> open · i lead · [ ] board · p PR · r refresh · q close"
local ROLE_WIDTH = 26
local LABEL_WIDTH = 9

local function width(text)
  return vim.fn.strdisplaywidth(text)
end

local function pad(text, columns)
  return text .. string.rep(" ", math.max(0, columns - width(text)))
end

local function fit(text, columns)
  if columns <= 0 then
    return ""
  end
  if width(text) <= columns then
    return text
  end
  local chars = vim.fn.strchars(text)
  while chars > 0 and width(vim.fn.strcharpart(text, 0, chars)) > columns - 1 do
    chars = chars - 1
  end
  return vim.fn.strcharpart(text, 0, chars) .. "…"
end

local function widest(values, floor)
  local columns = floor or 0
  for _, value in ipairs(values) do
    columns = math.max(columns, width(value))
  end
  return columns
end

local function builder()
  local out = { lines = {}, marks = {}, items = {} }
  function out.add(segments, item)
    local text, row = "", #out.lines
    for _, segment in ipairs(segments or {}) do
      local piece, hl = segment[1], segment[2]
      if hl and piece ~= "" then
        out.marks[#out.marks + 1] = { row = row, col = #text, end_col = #text + #piece, hl = hl }
      end
      text = text .. piece
    end
    out.lines[#out.lines + 1] = text
    if item then
      out.items[#out.lines] = item
    end
  end
  return out
end

---The highlight group that carries an agent's color.
---@param agent_id string
---@return string
function M.agent_hl(agent_id)
  return "LeaderAgent_" .. agent_id:gsub("[^%w_]", "_")
end

---The boards of a project in their own order.
---@param project table
---@return table[]
function M.boards(project)
  local boards = vim.list_extend({}, project.boards)
  table.sort(boards, function(a, b)
    return (a.order or 0) < (b.order or 0)
  end)
  return boards
end

---The tasks of one board, in the order of the plan.
---@param project table
---@param board_id string
---@return table[]
function M.tasks(project, board_id)
  return vim.tbl_filter(function(task)
    return task.boardId == board_id
  end, project.tasks)
end

---The board the team is on: the latest with a task that is not done, or the latest one.
---@param project table
---@return table? board
function M.current(project)
  local boards = M.boards(project)
  for index = #boards, 1, -1 do
    for _, task in ipairs(M.tasks(project, boards[index].id)) do
      if task.status ~= "done" then
        return boards[index]
      end
    end
  end
  return boards[#boards]
end

local function find(project, board_id)
  local boards = M.boards(project)
  for index, board in ipairs(boards) do
    if board.id == board_id then
      return board, index, #boards
    end
  end
  local current = M.current(project)
  if not current then
    return nil, 0, 0
  end
  return find(project, current.id)
end

---The board `delta` places after `board_id`, wrapping around.
---@param project table
---@param board_id string?
---@param delta integer
---@return table? board
function M.step(project, board_id, delta)
  local boards = M.boards(project)
  local _, index = find(project, board_id)
  if #boards == 0 then
    return nil
  end
  return boards[(index - 1 + delta) % #boards + 1]
end

---A span of seconds in one short unit.
---@param seconds integer
---@return string
function M.duration(seconds)
  if seconds < 60 then
    return seconds .. "s"
  elseif seconds < 3600 then
    return math.floor(seconds / 60) .. "m"
  elseif seconds < 86400 then
    return math.floor(seconds / 3600) .. "h"
  end
  return math.floor(seconds / 86400) .. "d"
end

---Whether an agent works, waits, needs the user in its terminal, ended, or is off.
---An agent ended when its program is gone and tmux still keeps its last screen.
---@param session table? its tmux session, with the seconds since it last wrote
---@param working_seconds number?
---@param asking boolean? its hooks say it stopped to ask the user something
---@return "working"|"idle"|"asking"|"ended"|"off"
function M.state(session, working_seconds, asking)
  if not session then
    return "off"
  end
  if session.ended then
    return "ended"
  end
  if asking then
    return "asking"
  end
  return session.age <= (working_seconds or 10) and "working" or "idle"
end

---The task an agent has in hand.
---@param project table
---@param agent_id string
---@return table? task
function M.task_of(project, agent_id)
  for _, status in ipairs(TASK_PRIORITY) do
    for index = #project.tasks, 1, -1 do
      local task = project.tasks[index]
      if task.ownerId == agent_id and task.status == status then
        return task
      end
    end
  end
  return nil
end

local function add_tasks(out, tasks, columns)
  if #tasks == 0 then
    out.add({ { " No tasks on this board.", "LeaderMuted" } })
    return
  end
  local ids = widest(vim.tbl_map(function(task) return task.id end, tasks))
  local owners = widest(vim.tbl_map(function(task) return task.ownerId or "—" end, tasks))
  for _, task in ipairs(tasks) do
    local look = TASK[task.status] or TASK.todo
    local pr = task.prNumber and ("  #" .. task.prNumber) or ""
    local title = fit(task.title or "", columns - (1 + 1 + 1 + ids + 2 + owners + 2) - width(pr))
    out.add({
      { " " },
      { look.icon, look.hl },
      { " " },
      { pad(task.id, ids), look.hl },
      { "  " },
      { pad(task.ownerId or "—", owners), task.ownerId and M.agent_hl(task.ownerId) or "LeaderMuted" },
      { "  " },
      { title, task.status == "done" and "LeaderMuted" or nil },
      { pr, "LeaderPr" },
    }, { kind = "task", id = task.id })
  end
end

local function name_of(project, agent_id)
  for _, agent in ipairs(project.team) do
    if agent.id == agent_id then
      return agent.name
    end
  end
  return agent_id or "?"
end

local function add_asks(out, project, asks, columns)
  local names = widest(vim.tbl_map(function(ask) return name_of(project, ask.from) end, asks))
  out.add({ { "For you", "LeaderTitle" }, { fit("  " .. ASK_KEYS, columns - 7), "LeaderMuted" } })
  for _, ask in ipairs(asks) do
    local tail = ask.waiting and WAITS or ""
    out.add({
      { " " },
      { ask.waiting and "!" or "·", ask.waiting and "LeaderBlocked" or "LeaderTodo" },
      { " " },
      { pad(name_of(project, ask.from), names), M.agent_hl(ask.from or "") },
      { "  " },
      { fit(ask.title, columns - (1 + 1 + 1 + names + 2) - width(tail)) },
      { tail, "LeaderBlocked" },
    }, { kind = "ask", id = ask.id })
  end
end

---The shells an agent keeps running in the background, as text: " · 2 shells".
---@param count integer?
---@return string
function M.shells(count)
  if not count or count < 1 then
    return ""
  end
  return (" · %d shell%s"):format(count, count == 1 and "" or "s")
end

local function add_agents(out, project, opts, columns)
  local sessions = opts.sessions or {}
  local asking = opts.asking or {}
  local names = widest(vim.tbl_map(function(agent) return agent.name end, project.team))
  local roles = math.min(ROLE_WIDTH, widest(vim.tbl_map(function(agent) return agent.role end, project.team)))
  local rows = {}
  for _, agent in ipairs(project.team) do
    local session = sessions[agent.id]
    local state = M.state(session, opts.working_seconds, asking[agent.id] ~= nil)
    local look = AGENT[state]
    rows[#rows + 1] = {
      agent = agent,
      look = look,
      label = state == "idle" and ("idle " .. M.duration(session.age)) or look.label or state,
      shells = session and not session.ended and M.shells((opts.shells or {})[agent.id]) or "",
      task = M.task_of(project, agent.id),
    }
  end
  local labels = widest(vim.tbl_map(function(row) return row.label .. row.shells end, rows), LABEL_WIDTH)
  out.add({ { "Agents", "LeaderTitle" }, { fit("  " .. AGENT_KEYS, columns - 6), "LeaderMuted" } })
  for _, row in ipairs(rows) do
    local agent, task = row.agent, row.task
    local task_id = task and ("  " .. task.id) or ""
    local room = math.max(0, math.min(roles, columns - (1 + 1 + 1 + names + 2 + 2) - labels - width(task_id)))
    out.add({
      { " " },
      { row.look.icon, row.look.hl },
      { " " },
      { pad(agent.name, names), M.agent_hl(agent.id) },
      { "  " },
      { pad(fit(agent.role, room), room), "LeaderMuted" },
      { "  " },
      { row.label, row.look.hl },
      { row.shells, "LeaderProgress" },
      { task and string.rep(" ", labels - width(row.label .. row.shells)) or "" },
      { task_id, task and (TASK[task.status] or TASK.todo).hl or nil },
    }, { kind = "agent", id = agent.id })
  end
  out.add({ { fit(" " .. LEGEND, columns), "LeaderMuted" } })
end

---Draws the board and the team as text.
local function left(seconds)
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then
    return minutes .. "m"
  elseif minutes < 1440 then
    return ("%dh%02dm"):format(math.floor(minutes / 60), minutes % 60)
  end
  return ("%dd%dh"):format(math.floor(minutes / 1440), math.floor(minutes % 1440 / 60))
end

---How much of Claude's five hours and of its week is used, and when each starts again:
---the hour when that is within a day, the day and the hour otherwise.
---@param usage table<string, { used: number, resets_at: integer? }>
---@param now integer
---@return { [1]: string, [2]: string? }[] chunks
function M.usage(usage, now)
  local chunks = { { "Claude", "LeaderTitle" } }
  for _, window in ipairs(USAGE) do
    local said = usage[window.key]
    if said then
      local over = said.resets_at and said.resets_at <= now
      local used = over and 0 or said.used
      local hl = used >= 80 and "LeaderBlocked" or used >= 50 and "LeaderReview" or "LeaderDone"
      chunks[#chunks + 1] = { "  " .. window.label .. " ", "LeaderMuted" }
      chunks[#chunks + 1] = { ("%d%%"):format(math.floor(used + 0.5)), hl }
      if said.resets_at and not over then
        local soon = said.resets_at - now < DAY_SECONDS
        local at = os.date(soon and "%H:%M" or "%a %H:%M", said.resets_at)
        chunks[#chunks + 1] = { (" until %s (%s)"):format(at, left(said.resets_at - now)), "LeaderMuted" }
      end
    end
  end
  return chunks
end

local function add_reviews(out, reviews, columns, age)
  local stale = age and age > STALE_SECONDS and ("  read %s ago"):format(M.duration(age)) or ""
  out.add({
    { "Pull requests", "LeaderTitle" },
    { fit("  " .. PR_KEYS, math.max(0, columns - 13 - width(stale))), "LeaderMuted" },
    { stale, "LeaderBlocked" },
  })
  local numbers = widest(vim.tbl_map(function(review) return "#" .. review.number end, reviews))
  local tasks = widest(vim.tbl_map(function(review) return review.task or "" end, reviews))
  local fixed = 1 + 2 + 1 + numbers + 2 + (tasks > 0 and tasks + 2 or 0)
  for index, review in ipairs(reviews) do
    local look = PR[review.state] or PR.wait
    local first = review.after[1]
    local short, long = look.label or "waits", nil
    if not look.label and first then
      local more = #review.after > 1 and (" +%d"):format(#review.after - 1) or ""
      short = ("after #%d%s"):format(first.number, more)
      long = ("after #%d: %s%s"):format(first.number, first.why, more)
    end
    local tail = long and columns - fixed - width(long) - 2 >= 16 and long or short
    local room = math.max(4, columns - fixed - width(tail) - 2)
    local title = review.title:gsub("^%[[^%]]+%]%s*", "")
    local chunks = {
      { " " },
      { pad(tostring(index), 2), "LeaderMuted" },
      { " " },
      { pad("#" .. review.number, numbers), "LeaderReview" },
      { "  " },
    }
    if tasks > 0 then
      vim.list_extend(chunks, { { pad(review.task or "", tasks), "LeaderMuted" }, { "  " } })
    end
    vim.list_extend(chunks, { { pad(fit(title, room), room) }, { "  " }, { tail, look.hl } })
    out.add(chunks, { kind = "pr", id = review.number })
  end
end

---@param project table
---@param opts { width: integer?, board_id: string?, sessions: table?, shells: table<string, integer>?, working_seconds: integer?, review: "idle"|"running"|nil }?
---@return { lines: string[], marks: table[], items: table<integer, { kind: string, id: string }>, board_id: string? }
function M.render(project, opts)
  opts = opts or {}
  local columns = opts.width or 60
  local out = builder()
  local board, index, total = find(project, opts.board_id)

  if opts.usage then
    out.add(M.usage(opts.usage, opts.now or os.time()))
    out.add()
  end

  if opts.review then
    local hint = REVIEW[opts.review] or REVIEW.idle
    local title = fit(REVIEW_TITLE, columns - width(hint) - 2)
    out.add({
      { title, opts.review == "running" and "LeaderProgress" or "LeaderReview" },
      { string.rep(" ", math.max(2, columns - width(title) - width(hint))) },
      { hint, "LeaderMuted" },
    }, { kind = "review" })
    out.add()
  end

  if board then
    local tasks = M.tasks(project, board.id)
    local done = #vim.tbl_filter(function(task) return task.status == "done" end, tasks)
    local progress = ("%d/%d done"):format(done, #tasks)
    local title = fit(project.name .. " › " .. board.title, columns - width(progress) - 2)
    out.add({
      { title, "LeaderTitle" },
      { string.rep(" ", math.max(2, columns - width(title) - width(progress))) },
      { progress, "LeaderMuted" },
    }, { kind = "board", id = board.id })
    out.add({ { ("board %d of %d"):format(index, total), "LeaderMuted" } })
    out.add()
    add_tasks(out, tasks, columns)
    out.board_id = board.id
  else
    out.add({ { fit(project.name, columns), "LeaderTitle" } })
    out.add()
    out.add({ { fit(" No board yet. Ask the lead for a plan.", columns), "LeaderMuted" } })
  end

  if project.plan_error then
    out.add()
    out.add({ { fit(" The plan is being written; showing the last one read.", columns), "LeaderBlocked" } })
  end
  if #(opts.asks or {}) > 0 then
    out.add()
    add_asks(out, project, opts.asks, columns)
  end
  out.add()
  add_agents(out, project, opts, columns)
  if #(opts.reviews or {}) > 0 then
    out.add()
    add_reviews(out, opts.reviews, columns, opts.reviews_age)
  end
  out.add()
  out.add({ { fit(KEYS, columns), "LeaderMuted" } })
  return out
end

local function section(lines, title, body)
  if body and body ~= "" then
    lines[#lines + 1] = ""
    lines[#lines + 1] = title
    for _, line in ipairs(vim.split(body, "\n", { plain = true })) do
      lines[#lines + 1] = "  " .. line
    end
  end
end

---Everything the lead wrote for one task, as text.
---@param project table
---@param task_id string
---@return string[]? lines
function M.detail(project, task_id)
  for _, task in ipairs(project.tasks) do
    if task.id == task_id then
      local lines = {
        task.id .. "  " .. (task.title or ""),
        ("%s · %s%s"):format(task.status or "todo", task.ownerId or "nobody yet", task.prNumber and (" · #" .. task.prNumber) or ""),
      }
      section(lines, "Needs", table.concat(task.needs or {}, "\n"))
      section(lines, "Files", table.concat(task.files or {}, "\n"))
      section(lines, "Done when", task.doneWhen)
      section(lines, "Description", task.description)
      section(lines, "Note", task.note)
      return lines
    end
  end
  return nil
end

---One thing an agent asked of the user, with its steps, as text.
---@param project table
---@param needs table what `project.needs` returned
---@param ask_id string
---@return string[]? lines
function M.ask_detail(project, needs, ask_id)
  for _, ask in ipairs(needs.asks or {}) do
    if ask.id == ask_id then
      local facts = { "from " .. name_of(project, ask.from) }
      if ask.task then
        facts[#facts + 1] = ask.task
      end
      if ask.waiting then
        facts[#facts + 1] = "waits for it"
      end
      local lines = { ask.title, table.concat(facts, " · ") }
      section(lines, "Steps", ask.details)
      return lines
    end
  end
  return nil
end

return M
