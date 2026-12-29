local api = vim.api
local board = require("leader.board")
local project = require("leader.project")
local tmux = require("leader.tmux")

local M = {}

local ns = api.nvim_create_namespace("leader")
local group = api.nvim_create_augroup("leader", { clear = true })
local views = {}

local LINKS = {
  LeaderTitle = "Title",
  LeaderMuted = "Comment",
  LeaderDone = "DiagnosticOk",
  LeaderReview = "DiagnosticInfo",
  LeaderProgress = "DiagnosticWarn",
  LeaderBlocked = "DiagnosticError",
  LeaderTodo = "Comment",
  LeaderWorking = "DiagnosticOk",
  LeaderIdle = "Comment",
  LeaderOff = "NonText",
  LeaderPr = "Special",
}

local function highlights(loaded)
  for name, target in pairs(LINKS) do
    api.nvim_set_hl(0, name, { link = target, default = true })
  end
  for _, agent in ipairs(loaded.team) do
    if type(agent.color) == "string" and agent.color:match("^#%x%x%x%x%x%x$") then
      api.nvim_set_hl(0, board.agent_hl(agent.id), { fg = agent.color })
    else
      api.nvim_set_hl(0, board.agent_hl(agent.id), { link = "Identifier", default = true })
    end
  end
end

local function plain(win)
  local options = { number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0", statuscolumn = "", list = false, spell = false }
  for option, value in pairs(options) do
    api.nvim_set_option_value(option, value, { win = win })
  end
end

local function agent_of(view, agent_id)
  for _, agent in ipairs(view.project.team) do
    if agent.id == agent_id then
      return agent
    end
  end
  return nil
end

local function lead_of(view)
  for _, agent in ipairs(view.project.team) do
    if agent.lead then
      return agent
    end
  end
  return view.project.team[1]
end

local function home_of(view)
  return view.config.homes .. "/" .. view.project.id
end

local function first_worker(view)
  local lead = lead_of(view)
  local fallback
  for _, wanted in ipairs({ "working", "idle", "off" }) do
    for _, agent in ipairs(view.project.team) do
      if agent ~= lead then
        fallback = fallback or agent
        if board.state(view.sessions[agent.id], view.config.working_seconds) == wanted then
          return agent
        end
      end
    end
  end
  return fallback
end

local quit

---The keys every pane shares: close the view, move between panes, and keep its buffer.
local function bind(view, buf)
  local config = view.config
  local function map(key, action, desc)
    vim.keymap.set("n", key, action, { buffer = buf, nowait = true, silent = true, desc = desc })
  end
  if config.close then
    map(config.close, function() quit(view) end, "Leader: close the view")
  end
  for direction, key in pairs(config.move or {}) do
    map(key, function() vim.cmd.wincmd(direction) end, "Leader: go to the pane on that side")
  end
  for _, key in ipairs(config.quiet or {}) do
    map(key, "<Nop>", "Leader: a pane keeps its buffer")
  end
end

local function put(view, pane, buf, label)
  local win = view.wins[pane]
  local old = view.bufs[pane]
  api.nvim_win_set_buf(win, buf)
  bind(view, buf)
  plain(win)
  api.nvim_set_option_value("winbar", " " .. label:gsub("%%", "%%%%"), { win = win })
  view.bufs[pane] = buf
  if old and old ~= buf and api.nvim_buf_is_valid(old) then
    pcall(api.nvim_buf_delete, old, { force = true })
  end
end

local function show_terminal(view, pane, argv, label)
  local typing = api.nvim_get_mode().mode == "t"
  local buf = api.nvim_create_buf(false, false)
  put(view, pane, buf, label)
  api.nvim_buf_call(buf, function()
    vim.fn.jobstart(argv, { term = true })
  end)
  local config = view.config
  if config.to_board then
    vim.keymap.set("t", config.to_board, function()
      M.to_board(view)
    end, { buffer = buf, silent = true, desc = "Leader: go to the board" })
  end
  if config.leave then
    vim.keymap.set("t", config.leave, function()
      vim.cmd.stopinsert()
    end, { buffer = buf, silent = true, desc = "Leader: stop typing, keep what was written" })
  end
  if config.interrupt then
    vim.keymap.set("n", config.interrupt, function()
      M.interrupt(view, pane)
    end, { buffer = buf, silent = true, desc = "Leader: send a real escape to this agent" })
  end
  plain(view.wins[pane])
  if typing and vim.bo[api.nvim_get_current_buf()].buftype == "terminal" then
    vim.cmd.startinsert()
  end
end

local function show_message(view, pane, lines, label)
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  put(view, pane, buf, label)
end

local function show_lead(view)
  local lead = lead_of(view)
  local session = lead and view.sessions[lead.id]
  local key = session and session.name or false
  local note = view.waking and "Waking the team…" or (view.config.wake and "Press w on the board to wake the team." or nil)
  if view.shown.lead == key and (key or view.shown.note == note) then
    return
  end
  view.shown.lead, view.shown.note = key, note
  if session then
    show_terminal(view, "lead", tmux.attach(view.config, session.name, false), lead.name .. " · lead · i types")
  else
    show_message(view, "lead", {
      "",
      ("  %s is not running."):format(lead and lead.name or "The lead"),
      "",
      note and ("  " .. note) or "  This side attaches as soon as the lead runs.",
    }, (lead and lead.name or "Lead") .. " · off")
  end
end

local function show_live(view)
  local agent = agent_of(view, view.selected)
  if not agent then
    return
  end
  local session = view.sessions[agent.id]
  local key = agent.id .. ":" .. (session and session.name or "")
  if view.shown.live == key then
    return
  end
  view.shown.live = key
  if session then
    show_terminal(view, "live", tmux.attach(view.config, session.name, true), agent.name .. " · live · i types")
  else
    show_message(view, "live", { "", ("  %s is not running."):format(agent.name) }, agent.name .. " · off")
  end
end

local function draw(view)
  local out = board.render(view.project, {
    width = math.max(20, api.nvim_win_get_width(view.wins.board) - 1),
    board_id = view.board_id,
    sessions = view.sessions,
    working_seconds = view.config.working_seconds,
    asks = view.needs.asks,
    asking = view.needs.asking,
  })
  if not vim.deep_equal(out.lines, view.lines) then
    vim.bo[view.board_buf].modifiable = true
    api.nvim_buf_set_lines(view.board_buf, 0, -1, false, out.lines)
    vim.bo[view.board_buf].modifiable = false
    if #out.lines ~= #(view.lines or {}) then
      local room = api.nvim_win_get_height(view.wins.board) + api.nvim_win_get_height(view.wins.live)
      api.nvim_win_set_height(view.wins.board, math.max(3, math.min(#out.lines, math.floor(room * 0.6))))
    end
  end
  api.nvim_buf_clear_namespace(view.board_buf, ns, 0, -1)
  for _, mark in ipairs(out.marks) do
    api.nvim_buf_set_extmark(view.board_buf, ns, mark.row, mark.col, { end_col = mark.end_col, hl_group = mark.hl })
  end
  view.lines, view.items = out.lines, out.items
end

local function alive(view)
  if not api.nvim_tabpage_is_valid(view.tab) or not api.nvim_buf_is_valid(view.board_buf) then
    return false
  end
  for _, win in pairs(view.wins) do
    if not api.nvim_win_is_valid(win) then
      return false
    end
  end
  return true
end

local function release(view)
  if view.timer then
    view.timer:stop()
    view.timer:close()
    view.timer = nil
  end
  views[view] = nil
  for _, buf in ipairs({ view.bufs.lead, view.bufs.live, view.board_buf }) do
    if buf and api.nvim_buf_is_valid(buf) then
      pcall(api.nvim_buf_delete, buf, { force = true })
    end
  end
end

---Reads the plan and the sessions again and redraws.
---@param view table
function M.refresh(view)
  if not alive(view) then
    release(view)
    return
  end
  local stamp = project.stamp(view.root)
  if stamp ~= view.stamp then
    local loaded = project.load(view.root, view.project)
    if loaded then
      view.project = loaded
      view.stamp = not loaded.plan_error and stamp or nil
      highlights(loaded)
    end
  end
  view.sessions = tmux.agents(view.config, view.project.id, view.project.team, tmux.running(view.config))
  view.needs = project.needs(home_of(view))
  if not agent_of(view, view.selected) then
    local worker = first_worker(view)
    view.selected = worker and worker.id or nil
  end
  draw(view)
  show_lead(view)
  show_live(view)
end

local function open_detail(lines, title)
  if not lines then
    return
  end
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  local columns = 0
  for _, line in ipairs(lines) do
    columns = math.max(columns, vim.fn.strdisplaywidth(line))
  end
  local width = math.max(20, math.min(columns + 2, vim.o.columns - 8))
  local height = math.max(1, math.min(#lines, vim.o.lines - 6))
  local win = api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    border = "rounded",
    style = "minimal",
    title = " " .. title .. " ",
  })
  api.nvim_set_option_value("wrap", true, { win = win })
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, function()
      if api.nvim_win_is_valid(win) then
        api.nvim_win_close(win, true)
      end
    end, { buffer = buf, nowait = true })
  end
end

local function item_under_cursor(view)
  return view.items[api.nvim_win_get_cursor(view.wins.board)[1]]
end

---Opens what the cursor is on: an agent's terminal or a task's detail.
---@param view table
function M.select(view)
  local item = item_under_cursor(view)
  if not item then
    return
  end
  if item.kind == "task" then
    open_detail(board.detail(view.project, item.id), item.id)
    return
  end
  if item.kind == "ask" then
    open_detail(board.ask_detail(view.project, view.needs, item.id), "For you")
    return
  end
  if item.kind ~= "agent" then
    return
  end
  if agent_of(view, item.id) == lead_of(view) then
    M.to_lead(view)
    return
  end
  view.selected = item.id
  show_live(view)
end

---Puts the cursor in the lead's terminal, ready to type.
---@param view table
function M.to_lead(view)
  api.nvim_set_current_win(view.wins.lead)
  if vim.bo[view.bufs.lead].buftype == "terminal" then
    vim.cmd.startinsert()
  end
end

---Wakes the team: starts the engine and every agent that has no session.
---What already runs is left alone, so this is safe every time the view opens.
---@param view table
---@return boolean started
function M.wake(view)
  local wake = view.config.wake
  if not wake or view.waking then
    return false
  end
  local argv = vim.list_extend(vim.deepcopy(wake), { view.root })
  local ok = pcall(vim.system, argv, { text = true }, vim.schedule_wrap(function(result)
    view.waking = false
    if not views[view] then
      return
    end
    local was_off = not view.shown.lead
    M.refresh(view)
    if result.code ~= 0 then
      local failed = {}
      for line in (result.stdout or ""):gmatch("[^\n]+") do
        if line:find(": failed", 1, true) then
          failed[#failed + 1] = line
        end
      end
      local said = #failed > 0 and table.concat(failed, "\n") or vim.trim(result.stderr or "")
      vim.notify("leader: " .. said, vim.log.levels.WARN)
    end
    if was_off and view.shown.lead and api.nvim_get_current_win() == view.wins.board then
      M.to_lead(view)
    end
  end))
  if not ok then
    vim.notify(("leader: could not run %s"):format(argv[1]), vim.log.levels.WARN)
    return false
  end
  view.waking = true
  M.refresh(view)
  return true
end

---Sends a real escape to an agent, the way a person interrupts it.
---@param view table
---@param pane string? "live" for the agent shown below; the lead otherwise
---@return boolean sent
function M.interrupt(view, pane)
  local agent
  if pane == "live" then
    agent = agent_of(view, view.selected)
  else
    agent = lead_of(view)
  end
  local session = agent and view.sessions[agent.id]
  return session ~= nil and tmux.send(view.config, session.name, "Escape")
end

---Answers what an agent asked of the user, on the line under the cursor: the user did it,
---or will not. The agent that asked is told by the engine.
---@param view table
---@param status "done"|"dismissed"
---@return boolean sent
function M.settle(view, status)
  local item = item_under_cursor(view)
  local settle = view.config.settle
  if not settle or not item or item.kind ~= "ask" then
    return false
  end
  local argv = vim.list_extend(vim.deepcopy(settle), {
    status == "done" and "done" or "dismiss",
    view.root,
    item.id,
    "--home",
    home_of(view),
  })
  local ok = pcall(vim.system, argv, { text = true }, vim.schedule_wrap(function(result)
    if result.code ~= 0 then
      vim.notify(vim.trim(result.stderr or "") ~= "" and vim.trim(result.stderr) or "leader: the answer was not saved", vim.log.levels.WARN)
    end
    if views[view] then
      M.refresh(view)
    end
  end))
  if not ok then
    vim.notify("leader: could not run " .. argv[1], vim.log.levels.ERROR)
  end
  return ok
end

---Puts the cursor on the board.
---@param view table
function M.to_board(view)
  vim.cmd.stopinsert()
  api.nvim_set_current_win(view.wins.board)
end

---Moves to the next or the previous board.
---@param view table
---@param delta integer
function M.step(view, delta)
  local target = board.step(view.project, view.board_id, delta)
  if target then
    view.board_id = target.id
    draw(view)
  end
end

---Opens the pull request of the task under the cursor in the browser.
---@param view table
function M.open_pr(view)
  local item = item_under_cursor(view)
  if not item or item.kind ~= "task" or not view.project.repo then
    return
  end
  for _, task in ipairs(view.project.tasks) do
    if task.id == item.id and task.prNumber then
      vim.ui.open(("https://github.com/%s/pull/%d"):format(view.project.repo, task.prNumber))
    end
  end
end

---Closes the view. The agents keep running: only this window on them goes away.
---@param view table
function M.close(view)
  local tab = view.tab
  if api.nvim_tabpage_is_valid(tab) then
    if #api.nvim_list_tabpages() > 1 then
      vim.cmd.tabclose({ args = { tostring(api.nvim_tabpage_get_number(tab)) }, bang = true })
    else
      api.nvim_set_current_tabpage(tab)
      vim.cmd("silent! only!")
      vim.cmd.enew()
    end
  end
  release(view)
end

quit = function(view)
  local standalone = view.standalone
  M.close(view)
  if standalone then
    vim.cmd.qall()
  end
end

local function empty_start()
  local buf = api.nvim_get_current_buf()
  return #api.nvim_tabpage_list_wins(0) == 1
    and api.nvim_buf_get_name(buf) == ""
    and vim.bo[buf].buftype == ""
    and not vim.bo[buf].modified
    and api.nvim_buf_line_count(buf) == 1
    and api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
end

---Opens the team view of the project at `root`.
---A standalone view is the whole editor: closing it quits Neovim.
---@param root string
---@param config table
---@param standalone boolean?
---@return table? view
function M.open(root, config, standalone)
  local loaded, err = project.load(root)
  if not loaded then
    vim.notify("leader: " .. err, vim.log.levels.ERROR)
    return nil
  end

  if not empty_start() then
    vim.cmd.tabnew()
  end
  local start_buf = api.nvim_get_current_buf()
  local lead_win = api.nvim_get_current_win()
  vim.cmd("botright vsplit")
  local board_win = api.nvim_get_current_win()
  vim.cmd("belowright split")
  local live_win = api.nvim_get_current_win()
  api.nvim_win_set_width(board_win, math.max(40, math.floor(vim.o.columns * config.board_width)))

  local board_buf = api.nvim_create_buf(false, true)
  vim.bo[board_buf].modifiable = false
  vim.bo[board_buf].filetype = "leader"
  api.nvim_win_set_buf(board_win, board_buf)
  plain(board_win)
  api.nvim_set_option_value("wrap", false, { win = board_win })
  api.nvim_set_option_value("cursorline", true, { win = board_win })

  local view = {
    root = root,
    config = config,
    project = loaded,
    stamp = project.stamp(root),
    tab = api.nvim_get_current_tabpage(),
    wins = { lead = lead_win, board = board_win, live = live_win },
    bufs = {},
    shown = {},
    sessions = {},
    needs = { asks = {}, asking = {} },
    items = {},
    board_buf = board_buf,
    standalone = standalone == true,
  }
  api.nvim_tabpage_set_var(view.tab, "leader_title", loaded.name .. " · team")
  pcall(api.nvim_buf_set_name, board_buf, "leader://" .. loaded.name)
  views[view] = true
  highlights(loaded)

  local keys = {
    ["<CR>"] = function() M.select(view) end,
    i = function() M.to_lead(view) end,
    ["]"] = function() M.step(view, 1) end,
    ["["] = function() M.step(view, -1) end,
    p = function() M.open_pr(view) end,
    r = function() M.refresh(view) end,
    w = function() M.wake(view) end,
    d = function() M.settle(view, "done") end,
    x = function() M.settle(view, "dismissed") end,
  }
  for key, action in pairs(keys) do
    vim.keymap.set("n", key, action, { buffer = board_buf, nowait = true, silent = true })
  end
  bind(view, board_buf)

  M.refresh(view)
  if api.nvim_buf_is_valid(start_buf) and #vim.fn.win_findbuf(start_buf) == 0 then
    pcall(api.nvim_buf_delete, start_buf, { force = true })
  end

  view.timer = vim.uv.new_timer()
  view.timer:start(config.interval, config.interval, vim.schedule_wrap(function()
    if view.timer then
      M.refresh(view)
    end
  end))

  if view.shown.lead then
    M.to_lead(view)
  else
    api.nvim_set_current_win(board_win)
  end
  M.wake(view)
  return view
end

api.nvim_create_autocmd("TabClosed", {
  group = group,
  callback = function()
    for view in pairs(views) do
      if not alive(view) then
        release(view)
      end
    end
  end,
})

api.nvim_create_autocmd("ColorScheme", {
  group = group,
  callback = function()
    for view in pairs(views) do
      highlights(view.project)
    end
  end,
})

return M
