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

local quit
local close_ask
local sync_mouse

local SCROLL = {
  up = { key = "PPage" },
  down = { key = "NPage" },
  top = { key = "C-Home" },
  bottom = { key = "C-End" },
  line_up = { wheel = "\27[<64;10;5M" },
  line_down = { wheel = "\27[<65;10;5M" },
}
local WHEEL_LINES = 3
local TURN_MS = 1400
local mouse_before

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

---Whether `count` lines up (`k`) or down (`j`) would take the cursor past what the window
---shows, which is where the window itself would scroll: `scrolloff` lines before its edge.
local function leaves_screen(key, count)
  local line = api.nvim_win_get_cursor(0)[1]
  local first, last = vim.fn.line("w0"), vim.fn.line("w$")
  local margin = math.min(vim.wo.scrolloff, math.floor((api.nvim_win_get_height(0) - 1) / 2))
  if key == "k" then
    return line - count < (first > 1 and first + margin or 1)
  end
  return line + count > (last < api.nvim_buf_line_count(0) and last - margin or last)
end

---The keys that move through a conversation from a terminal that is not being typed in.
---Inside the screen `j` and `k` move the cursor as always; on its first or last line they
---move the conversation instead, the way a buffer scrolls.
local function scroll_keys(view, buf, agent_id)
  local keys = view.config.scroll
  local function map(key, action)
    vim.keymap.set("n", key, action, { buffer = buf, nowait = true, silent = true, desc = "Leader: move through the conversation" })
  end
  local function go(how, count)
    return function()
      M.scroll(view, agent_id, how, count)
    end
  end
  if keys then
    for how, key in pairs({ up = keys.up, down = keys.down, top = keys.top, bottom = keys.bottom }) do
      if key then
        map(key, go(how))
      end
    end
    map("<PageUp>", go("up"))
    map("<PageDown>", go("down"))
    if keys.lines then
      for key, how in pairs({ k = "line_up", j = "line_down" }) do
        map(key, function()
          local count = vim.v.count1
          if leaves_screen(key, count) then
            M.scroll(view, agent_id, how, count)
          else
            vim.cmd.normal({ args = { count .. key }, bang = true })
          end
        end)
      end
    end
  end
  if view.config.wheel then
    map("<ScrollWheelUp>", go("line_up", WHEEL_LINES))
    map("<ScrollWheelDown>", go("line_down", WHEEL_LINES))
  end
end

---The keys of a terminal: back to the board, stop typing, and a real escape for its agent.
local function terminal_keys(view, buf, agent_id)
  local config = view.config
  scroll_keys(view, buf, agent_id)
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
      M.interrupt(view, agent_id)
    end, { buffer = buf, silent = true, desc = "Leader: send a real escape to this agent" })
  end
end

local function show_terminal(view, pane, argv, label)
  local typing = api.nvim_get_mode().mode == "t"
  local buf = api.nvim_create_buf(false, false)
  put(view, pane, buf, label)
  api.nvim_buf_call(buf, function()
    vim.fn.jobstart(argv, { term = true })
  end)
  terminal_keys(view, buf, nil)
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

local function terminal_runs(buf)
  local job = buf and api.nvim_buf_is_valid(buf) and vim.b[buf].terminal_job_id
  return job ~= nil and job ~= false and vim.fn.jobwait({ job }, 0)[1] == -1
end

local function show_lead(view)
  local lead = lead_of(view)
  local session = lead and view.sessions[lead.id]
  local live = session ~= nil and not session.ended
  local key = session and (session.name .. (session.ended and ":ended" or "")) or false
  local note = view.waking and "Waking the team…" or (view.config.wake and "Press w on the board to wake the team." or nil)
  if view.shown.lead == key then
    if live and terminal_runs(view.bufs.lead) then
      return
    end
    if not live and view.shown.note == note then
      return
    end
  end
  view.shown.lead, view.shown.note = key, note
  if live then
    show_terminal(view, "lead", tmux.attach(view.config, session.name), lead.name .. " · lead · i types")
  elseif session then
    local back = view.config.wake and "Press w on the board: it comes back with the same conversation." or nil
    show_message(view, "lead", {
      "",
      ("  %s's session ended."):format(lead.name),
      "",
      "  " .. (view.waking and "Waking the team…" or back or "Start it again to go on."),
    }, lead.name .. " · ended")
  else
    show_message(view, "lead", {
      "",
      ("  %s is not running."):format(lead and lead.name or "The lead"),
      "",
      note and ("  " .. note) or "  This side attaches as soon as the lead runs.",
    }, (lead and lead.name or "Lead") .. " · off")
  end
end

local function say(text, level)
  vim.notify("leader: " .. text, level or vim.log.levels.INFO)
end

---The session of an agent that can be shown and written to. Says why when there is none.
local function session_for(view, agent_id)
  local agent = agent_of(view, agent_id)
  local session = agent and view.sessions[agent.id]
  if not session then
    say(("%s is not running."):format(agent and agent.name or agent_id))
    return nil
  end
  if session.ended then
    say(("%s's session ended. Press w on the board to bring it back."):format(agent.name))
    return nil
  end
  return session, agent
end

---Opens a window over the view for `buf`, at the share of the screen `agent_size` names.
local function float(view, buf, title)
  local share = view.config.agent_size
  local width = math.max(20, math.min(vim.o.columns - 2, math.floor(vim.o.columns * share)))
  local height = math.max(5, math.min(vim.o.lines - 4, math.floor(vim.o.lines * share)))
  return api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    border = "rounded",
    style = "minimal",
    title = title,
  })
end

local EDITORS = { nvim = true, vim = true, vi = true, less = true }

---Whether a program that takes the whole screen and needs every key, like the Neovim that
---shows a diff, runs under the terminal's job right now.
local function runs_editor(job)
  local listed = vim.system({ "ps", "-A", "-o", "pid=,ppid=,comm=" }, { text = true }):wait()
  local children, names = {}, {}
  for line in (listed.stdout or ""):gmatch("[^\n]+") do
    local pid, parent, name = line:match("^%s*(%d+)%s+(%d+)%s+(.-)%s*$")
    if pid then
      children[parent] = children[parent] or {}
      table.insert(children[parent], pid)
      names[pid] = vim.fs.basename(name)
    end
  end
  local queue = { tostring(vim.fn.jobpid(job)) }
  while #queue > 0 do
    for _, pid in ipairs(children[table.remove(queue)] or {}) do
      if EDITORS[names[pid]] then
        return true
      end
      queue[#queue + 1] = pid
    end
  end
  return false
end

local function review_state(view)
  if not view.config.review then
    return nil
  end
  return view.review and terminal_runs(view.review.buf) and "running" or "idle"
end

---Puts the review's window away. What runs in it keeps running.
local function hide_review(view)
  local shown = view.review
  if shown and shown.win then
    if api.nvim_win_is_valid(shown.win) then
      pcall(api.nvim_win_close, shown.win, true)
    end
    shown.win = nil
  end
end

---Ends the review: its window, its terminal and whatever still runs in it.
local function end_review(view)
  local shown = view.review
  if not shown then
    return
  end
  hide_review(view)
  view.review = nil
  if api.nvim_buf_is_valid(shown.buf) then
    pcall(api.nvim_buf_delete, shown.buf, { force = true })
  end
end

local function close_agent(view)
  local shown = view.agent
  if not shown then
    return
  end
  view.agent = nil
  if api.nvim_win_is_valid(shown.win) then
    pcall(api.nvim_win_close, shown.win, true)
  end
  if api.nvim_buf_is_valid(shown.buf) then
    pcall(api.nvim_buf_delete, shown.buf, { force = true })
  end
end

local function draw(view)
  local out = board.render(view.project, {
    width = math.max(20, api.nvim_win_get_width(view.wins.board) - 1),
    board_id = view.board_id,
    sessions = view.sessions,
    shells = view.shells,
    working_seconds = view.config.working_seconds,
    asks = view.needs.asks,
    asking = view.needs.asking,
    review = review_state(view),
    usage = view.needs.usage,
    reviews = view.needs.reviews,
    reviews_age = view.needs.reviews_at and math.max(0, os.time() - view.needs.reviews_at) or nil,
  })
  if not vim.deep_equal(out.lines, api.nvim_buf_get_lines(view.board_buf, 0, -1, false)) then
    vim.bo[view.board_buf].modifiable = true
    api.nvim_buf_set_lines(view.board_buf, 0, -1, false, out.lines)
    vim.bo[view.board_buf].modifiable = false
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
  close_agent(view)
  end_review(view)
  close_ask(view)
  sync_mouse()
  for _, buf in ipairs({ view.bufs.lead, view.board_buf }) do
    if buf and api.nvim_buf_is_valid(buf) then
      pcall(api.nvim_buf_delete, buf, { force = true })
    end
  end
end

---Asks every running agent's terminal how many shells it keeps running, without waiting.
---The board is drawn again when an answer changes what it shows.
local function count_shells(view)
  for agent_id in pairs(view.shells) do
    if not view.sessions[agent_id] then
      view.shells[agent_id] = nil
    end
  end
  for agent_id, session in pairs(view.sessions) do
    if not view.counting[agent_id] and not session.ended then
      view.counting[agent_id] = true
      tmux.screen(view.config, session.name, function(screen)
        view.counting[agent_id] = nil
        local count = tmux.shells(screen)
        if views[view] and view.sessions[agent_id] and view.shells[agent_id] ~= count then
          view.shells[agent_id] = count
          if alive(view) then
            draw(view)
          end
        end
      end)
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
  count_shells(view)
  draw(view)
  show_lead(view)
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

---Opens an agent's own terminal over the view, at the size it is shown, ready to type.
---Its window follows that size, so its prompt and its menus are on screen. The close key
---and the key that goes to the board both put it away; the agent keeps running.
---@param view table
---@param agent_id string
---@return boolean opened
function M.open_agent(view, agent_id)
  local session, agent = session_for(view, agent_id)
  if not session then
    return false
  end
  close_agent(view)
  hide_review(view)
  local buf = api.nvim_create_buf(false, false)
  local win = float(view, buf, (" %s · i types · %s closes "):format(agent.name, view.config.close or "q"))
  view.agent = { win = win, buf = buf, id = agent.id }
  vim.fn.jobstart(tmux.attach(view.config, session.name), { term = true })
  terminal_keys(view, buf, agent.id)
  vim.keymap.set("n", view.config.close or "q", function()
    M.to_board(view)
  end, { buffer = buf, nowait = true, silent = true, desc = "Leader: put this agent's terminal away" })
  for _, key in ipairs(view.config.quiet or {}) do
    vim.keymap.set("n", key, "<Nop>", { buffer = buf, nowait = true, silent = true })
  end
  api.nvim_create_autocmd("WinLeave", {
    buffer = buf,
    callback = function()
      vim.schedule(function()
        if view.agent and view.agent.buf == buf and api.nvim_get_current_win() ~= win then
          close_agent(view)
        end
      end)
    end,
  })
  vim.cmd.startinsert()
  return true
end

---Opens the review of a pull request over the view: a terminal in the project's folder that
---runs the `review` command, which asks for the number and hands over to the team's own
---review-pr. The key that stops typing does so while review-pr prints and asks, so its
---output can be read from top to bottom like any buffer; while the Neovim of the diff is
---open that key goes to it instead, as every other key does. The key that goes to the
---board puts the window away while the review keeps running. Opening it again goes back to the same review. It closes by itself when
---the command ends well, and stays to be read when it does not.
---@param view table
---@param number integer? the pull request to start with, when no review is running yet
---@return boolean opened
function M.open_review(view, number)
  local argv = view.config.review
  if not argv then
    return false
  end
  if number then
    if view.review and terminal_runs(view.review.buf) then
      say("A review is already running: it is shown as you left it.")
    else
      argv = vim.list_extend(vim.deepcopy(argv), { ".", tostring(number) })
    end
  end
  close_agent(view)
  hide_review(view)
  if view.review and not terminal_runs(view.review.buf) then
    end_review(view)
  end
  local shown = view.review
  local buf = shown and shown.buf or api.nvim_create_buf(false, false)
  local hints = {}
  if view.config.leave then
    hints[#hints + 1] = ("%s stops typing, to read it · i types"):format(view.config.leave)
  end
  if view.config.to_board then
    hints[#hints + 1] = ("%s board, it keeps running"):format(view.config.to_board)
  end
  local title = (" %s "):format(table.concat(vim.list_extend({ "Review a pull request" }, hints), " · "))
  local win = float(view, buf, title)
  if shown then
    shown.win = win
  else
    view.review = { buf = buf, win = win }
    vim.fn.jobstart(argv, {
      term = true,
      cwd = view.project.root,
      on_exit = function(_, code)
        vim.schedule(function()
          if not views[view] or not view.review or view.review.buf ~= buf then
            return
          end
          if code == 0 then
            local inside = api.nvim_get_current_buf() == buf
            end_review(view)
            if inside and alive(view) then
              vim.cmd.stopinsert()
              api.nvim_set_current_win(view.wins.board)
            end
          end
          M.refresh(view)
        end)
      end,
    })
    if view.config.to_board then
      vim.keymap.set("t", view.config.to_board, function()
        M.to_board(view)
      end, { buffer = buf, silent = true, desc = "Leader: go to the board, the review keeps running" })
    end
    if view.config.leave then
      local escape = api.nvim_replace_termcodes(view.config.leave, true, false, true)
      vim.keymap.set("t", view.config.leave, function()
        local job = vim.b[buf].terminal_job_id
        if job and runs_editor(job) then
          api.nvim_chan_send(job, escape)
        else
          vim.cmd.stopinsert()
        end
      end, { buffer = buf, silent = true, desc = "Leader: stop typing to read the review, unless an editor runs in it" })
    end
    vim.keymap.set("n", view.config.close or "q", function()
      M.to_board(view)
    end, { buffer = buf, nowait = true, silent = true, desc = "Leader: put the review away" })
    for _, key in ipairs(view.config.quiet or {}) do
      vim.keymap.set("n", key, "<Nop>", { buffer = buf, nowait = true, silent = true })
    end
    api.nvim_create_autocmd("WinLeave", {
      buffer = buf,
      callback = function()
        vim.schedule(function()
          local now = view.review
          if now and now.buf == buf and now.win and api.nvim_get_current_win() ~= now.win then
            hide_review(view)
          end
        end)
      end,
    })
  end
  vim.cmd.startinsert()
  M.refresh(view)
  return true
end

close_ask = function(view)
  local shown = view.ask
  if not shown then
    return
  end
  view.ask = nil
  vim.cmd.stopinsert()
  for _, win in ipairs({ shown.input_win, shown.detail_win }) do
    if api.nvim_win_is_valid(win) then
      pcall(api.nvim_win_close, win, true)
    end
  end
end

---Opens what an agent asked of the user, with a box under it to write the answer.
---Enter sends what was written to the agent that asked and closes its ask; so does the
---close key. An empty box sends nothing, and `<C-c>` throws away what was written.
---@param view table
---@param ask_id string
---@return boolean opened
function M.open_ask(view, ask_id)
  local lines = board.ask_detail(view.project, view.needs, ask_id)
  if not lines then
    return false
  end
  if not view.config.settle then
    open_detail(lines, "For you")
    return true
  end
  close_ask(view)
  local columns = 0
  for _, line in ipairs(lines) do
    columns = math.max(columns, vim.fn.strdisplaywidth(line))
  end
  local box = 3
  local width = math.max(20, math.min(math.max(columns + 2, 60), vim.o.columns - 8))
  local height = math.max(1, math.min(#lines, vim.o.lines - 8 - box))
  local row = math.max(0, math.floor((vim.o.lines - height - box - 4) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))
  local close_key = view.config.close or "q"

  local function float(buf, enter, opts)
    vim.bo[buf].bufhidden = "wipe"
    local win = api.nvim_open_win(buf, enter, vim.tbl_extend("force", {
      relative = "editor",
      width = width,
      col = col,
      border = "rounded",
      style = "minimal",
    }, opts))
    api.nvim_set_option_value("wrap", true, { win = win })
    api.nvim_set_option_value("linebreak", true, { win = win })
    return win
  end

  local detail_buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(detail_buf, 0, -1, false, lines)
  vim.bo[detail_buf].modifiable = false
  local detail_win = float(detail_buf, false, { height = height, row = row, title = " For you " })
  local input_buf = api.nvim_create_buf(false, true)
  local input_win = float(input_buf, true, {
    height = box,
    row = row + height + 2,
    title = (" Your answer · <CR> sends · %s closes "):format(close_key),
  })
  view.ask = { id = ask_id, detail_win = detail_win, input_win = input_win, input_buf = input_buf }

  local function written()
    local text = table.concat(api.nvim_buf_get_lines(input_buf, 0, -1, false), " ")
    return vim.trim((text:gsub("%s+", " ")))
  end
  local function send()
    local text = written()
    if text == "" then
      return false
    end
    close_ask(view)
    M.settle(view, "done", ask_id, text)
    return true
  end
  local function map(buf, modes, key, action)
    vim.keymap.set(modes, key, action, { buffer = buf, nowait = true, silent = true })
  end
  map(input_buf, { "n", "i" }, "<CR>", function()
    if not send() then
      say("Write your answer first. " .. close_key .. " closes.")
    end
  end)
  map(input_buf, { "n", "i" }, "<C-c>", function() close_ask(view) end)
  for _, buf in ipairs({ input_buf, detail_buf }) do
    map(buf, "n", close_key, function()
      if not send() then
        close_ask(view)
      end
    end)
    api.nvim_create_autocmd("WinLeave", {
      buffer = buf,
      callback = function()
        vim.schedule(function()
          local current = api.nvim_get_current_win()
          if view.ask and view.ask.input_buf == input_buf and current ~= input_win and current ~= detail_win then
            close_ask(view)
          end
        end)
      end,
    })
  end
  vim.cmd.startinsert()
  return true
end

---Opens what the cursor is on: an agent's terminal or a task's detail.
---@param view table
function M.select(view)
  local item = item_under_cursor(view)
  if not item then
    return
  end
  if item.kind == "review" then
    M.open_review(view)
    return
  end
  if item.kind == "pr" then
    M.open_review(view, item.id)
    return
  end
  if item.kind == "task" then
    open_detail(board.detail(view.project, item.id), item.id)
    return
  end
  if item.kind == "ask" then
    M.open_ask(view, item.id)
    return
  end
  if item.kind ~= "agent" then
    return
  end
  if agent_of(view, item.id) == lead_of(view) then
    M.to_lead(view)
    return
  end
  M.open_agent(view, item.id)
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

---Moves through an agent's conversation. Claude Code keeps the whole screen and scrolls
---its own conversation, so neither tmux nor the terminal buffer holds what is above: it is
---asked to move, with the page keys, or with the wheel for single lines. It takes a turn of
---the wheel within about a second and a half for a bounce and drops its first line, so a
---quick turn sends one more.
---@param view table
---@param agent_id string? the lead when left out
---@param how "up"|"down"|"top"|"bottom"|"line_up"|"line_down"
---@param count integer? lines, for line_up and line_down
---@return boolean sent
function M.scroll(view, agent_id, how, count)
  local agent
  if agent_id then
    agent = agent_of(view, agent_id)
  else
    agent = lead_of(view)
  end
  local session = agent and view.sessions[agent.id]
  local move = SCROLL[how]
  if not session or session.ended or not move then
    return false
  end
  if move.key then
    return tmux.send(view.config, session.name, move.key)
  end
  count = math.max(1, count or 1)
  local last, now = view.wheeled[session.name], vim.uv.now()
  if last and last.how ~= how and now - last.at < TURN_MS then
    count = count + 1
  end
  view.wheeled[session.name] = { how = how, at = now }
  return tmux.write(view.config, session.name, string.rep(move.wheel, count))
end

---Sends a real escape to an agent, the way a person interrupts it.
---@param view table
---@param agent_id string? the lead when left out
---@return boolean sent
function M.interrupt(view, agent_id)
  local agent
  if agent_id then
    agent = agent_of(view, agent_id)
  else
    agent = lead_of(view)
  end
  local session = agent and view.sessions[agent.id]
  return session ~= nil and tmux.send(view.config, session.name, "Escape")
end

---Tells an agent which model or effort to use, the way it is typed in its terminal:
---`/model sonnet`, `/effort high`. Nothing is typed over a menu, a question or a line
---that is half written. Afterwards the agent's own answer is read back and said.
---@param view table
---@param agent_id string
---@param what "model"|"effort"
---@param value string
---@param on_done fun(answer: string?)? called with what the agent answered, or nil
---@return boolean typed
function M.set(view, agent_id, what, value, on_done)
  local config = view.config
  local session, agent = session_for(view, agent_id)
  if not session then
    return false
  end
  local typed = tmux.prompt(tmux.screen(config, session.name))
  if typed == nil then
    say(("%s has a menu or a question open. <CR> on its line opens its terminal."):format(agent.name), vim.log.levels.WARN)
    return false
  end
  if typed ~= "" then
    say(("%s has a line half written. <CR> on its line opens its terminal."):format(agent.name), vim.log.levels.WARN)
    return false
  end
  if not tmux.write(config, session.name, ("/%s %s"):format(what, value)) then
    say(("%s could not be written to."):format(agent.name), vim.log.levels.WARN)
    return false
  end
  vim.defer_fn(function()
    tmux.send(config, session.name, "Enter")
    vim.defer_fn(function()
      tmux.screen(config, session.name, function(screen)
        local answer = tmux.answer(screen, what)
        if answer then
          say(("%s · %s %s"):format(agent.name, what, answer))
        else
          say(("%s did not answer to /%s %s. <CR> on its line opens its terminal."):format(agent.name, what, value), vim.log.levels.WARN)
        end
        if on_done then
          on_done(answer)
        end
      end)
    end, config.answer_ms)
  end, config.enter_ms)
  return true
end

---Asks which model or effort the agent under the cursor should use, and tells it.
---@param view table
---@param what "model"|"effort"
function M.choose(view, what)
  local item = item_under_cursor(view)
  local agent = item and item.kind == "agent" and agent_of(view, item.id)
  local choices = what == "model" and view.config.models or view.config.efforts
  if not agent or not choices then
    return
  end
  vim.ui.select(choices, { prompt = ("%s · %s"):format(agent.name, what) }, function(choice)
    if choice then
      M.set(view, agent.id, what, choice)
    end
  end)
end

---Answers what an agent asked of the user: the user did it, or will not. The agent that
---asked is told by the engine, with the user's own words when there are any.
---@param view table
---@param status "done"|"dismissed"
---@param ask_id string? the ask on the line under the cursor when left out
---@param note string? what the user answers, in one line
---@return boolean sent
function M.settle(view, status, ask_id, note)
  local settle = view.config.settle
  if not ask_id then
    local item = item_under_cursor(view)
    ask_id = item and item.kind == "ask" and item.id or nil
  end
  if not settle or not ask_id then
    return false
  end
  local argv = vim.list_extend(vim.deepcopy(settle), {
    status == "done" and "done" or "dismiss",
    view.root,
    ask_id,
    "--home",
    home_of(view),
  })
  if note and note ~= "" then
    argv[#argv + 1] = "--note=" .. note
  end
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
  close_agent(view)
  hide_review(view)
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
  if not item or not view.project.repo then
    return
  end
  if item.kind == "pr" then
    vim.ui.open(("https://github.com/%s/pull/%d"):format(view.project.repo, item.id))
    return
  end
  if item.kind ~= "task" then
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
    wins = { lead = lead_win, board = board_win },
    bufs = {},
    shown = {},
    sessions = {},
    shells = {},
    counting = {},
    wheeled = {},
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
    m = function() M.choose(view, "model") end,
    e = function() M.choose(view, "effort") end,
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

---Lets the mouse wheel reach Claude Code while the cursor is in a terminal of a view, and
---puts the user's own `mouse` setting back as soon as it leaves.
sync_mouse = function()
  local buf = api.nvim_get_current_buf()
  local wanted = false
  for view in pairs(views) do
    local inside = buf == view.bufs.lead or (view.agent ~= nil and buf == view.agent.buf)
    if view.config.wheel and inside and vim.bo[buf].buftype == "terminal" then
      wanted = true
    end
  end
  if wanted and vim.o.mouse ~= "a" then
    if mouse_before == nil then
      mouse_before = vim.o.mouse
    end
    vim.o.mouse = "a"
  elseif not wanted and mouse_before ~= nil then
    vim.o.mouse = mouse_before
    mouse_before = nil
  end
end

api.nvim_create_autocmd({ "WinEnter", "BufEnter", "TermOpen", "WinClosed" }, {
  group = group,
  callback = function()
    vim.schedule(sync_mouse)
  end,
})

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
