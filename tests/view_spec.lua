local h = require("helpers")

if vim.fn.executable("tmux") == 0 then
  return {}
end

local SOCKET = vim.fn.tempname() .. ".sock"
local TMUX = { "tmux", "-S", SOCKET, "-f", "/dev/null" }

local function tmux(...)
  local argv = vim.list_extend(vim.deepcopy(TMUX), { ... })
  return vim.system(argv, { text = true }):wait()
end

local function stop_server()
  tmux("kill-server")
  vim.fn.delete(SOCKET)
end

local function start(name, script)
  script = script or ("while :; do echo tick-" .. name .. "; sleep 1; done")
  tmux("new-session", "-d", "-s", name, "-x", "100", "-y", "30", "sh", "-c", script)
end

local function local_map(buf, mode, key)
  return vim.api.nvim_buf_call(buf, function()
    local found = vim.fn.maparg(key, mode, false, true)
    return found.buffer == 1 and found or nil
  end)
end

local function alive(name)
  return tmux("has-session", "-t", "=" .. name).code == 0
end

local HOMES = vim.fn.tempname()
local HOME = HOMES .. "/demo"

local function ask(id, from, title, waiting)
  return { id = id, fromId = from, taskId = vim.NIL, title = title, details = "Steps for " .. id, waiting = waiting, status = "open", at = id }
end

local function write_home(file, value)
  vim.fn.mkdir(HOME, "p")
  vim.fn.writefile({ vim.json.encode(value) }, HOME .. "/" .. file)
end

local function with_view(sessions, run, opts)
  for _, name in ipairs(sessions) do start(name) end
  local leader = require("leader")
  leader.setup(vim.tbl_extend("force", { tmux = TMUX, wake = false, settle = false, review = false, homes = HOMES, interval = 60000 }, opts or {}))
  local view = assert(leader.open(h.demo))
  local ok, err = xpcall(run, debug.traceback, view, require("leader.view"))
  pcall(require("leader.view").close, view)
  stop_server()
  vim.cmd("silent! tabonly")
  vim.fn.delete(HOMES, "rf")
  if not ok then error(err, 0) end
end

local function lines(view)
  return vim.api.nvim_buf_get_lines(view.board_buf, 0, -1, false)
end

local function is_terminal(win)
  return vim.bo[vim.api.nvim_win_get_buf(win)].buftype == "terminal"
end

local function text(win)
  return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
end

local RULE = string.rep("─", 40)

---A stand-in for Claude Code: it draws the prompt between two rules, the line under it,
---and answers `/model` and `/effort` the way Claude Code does.
local function claude(typed, footer)
  return table.concat({
    ("box() { printf '%%s\\n❯ %%s\\n%%s\\n  %%s\\n' '%s' \"$1\" '%s' '%s'; }"):format(RULE, RULE, footer or "auto mode on"),
    ("box '%s'"):format(typed or ""),
    "while IFS= read -r line; do",
    '  case "$line" in',
    '    "/model sonnet") echo "  ⎿  Set model to Sonnet 5.6 and saved as your default for new sessions";;',
    '    "/effort high") echo "  ⎿  Set effort level to high (saved as your default for new sessions): Comprehensive";;',
    '    *) echo "  ⎿  got: $line";;',
    "  esac",
    "  box ''",
    "done",
  }, "\n")
end

local function screen_of(name)
  return tmux("capture-pane", "-p", "-t", "=" .. name .. ":").stdout
end

local function clients()
  local out = vim.trim(tmux("list-clients", "-F", "#{client_name}").stdout)
  return out == "" and 0 or #vim.split(out, "\n")
end

local function notices(run)
  local said, notify = {}, vim.notify
  vim.notify = function(message, level) said[#said + 1] = { message, level } end
  local ok, err = xpcall(run, debug.traceback, said)
  vim.notify = notify
  if not ok then error(err, 0) end
  return said
end

local function goto_line(view, needle)
  local _, number = h.line_with(lines(view), needle)
  vim.api.nvim_win_set_cursor(view.wins.board, { number, 0 })
end

return {
  { "the tab shows the lead and the board, and no agent until one is asked for", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view)
      h.eq(2, #vim.api.nvim_tabpage_list_wins(view.tab))
      h.truthy(is_terminal(view.wins.lead), "the lead is a terminal")
      h.eq(view.board_buf, vim.api.nvim_win_get_buf(view.wins.board))
      h.eq(nil, view.agent)
      h.has(lines(view)[1], "demo › Demo board")
      h.has(h.line_with(lines(view), "Nana"), "working")
      h.has(h.line_with(lines(view), "Camilin"), "off")
      h.eq(false, vim.bo[view.board_buf].modifiable)
      vim.wait(3000, function() return clients() == 1 end, 50)
      h.eq(1, clients(), "only the lead is attached")
    end)
  end },

  { "enter on an agent opens its terminal over the view, ready for its menus", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view, ui)
      goto_line(view, "Nana")
      ui.select(view)
      h.truthy(view.agent, "nana's terminal is open")
      h.eq("nana", view.agent.id)
      h.eq(view.agent.win, vim.api.nvim_get_current_win())
      h.truthy(is_terminal(view.agent.win), "it is a terminal")
      h.truthy(vim.api.nvim_win_get_config(view.agent.win).relative ~= "", "it floats over the view")
      h.eq(2, #vim.api.nvim_tabpage_list_wins(view.tab) - 1, "the lead and the board stay where they are")
      vim.wait(3000, function() return text(view.agent.win):find("tick-hq-demo-nana", 1, true) ~= nil end, 50)
      h.has(text(view.agent.win), "tick-hq-demo-nana")
    end)
  end },

  { "an agent's window takes the size it is shown at, so its last lines are on screen", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view, ui)
      tmux("set-option", "-g", "status", "off")
      h.eq("100x30\n", tmux("list-windows", "-t", "=hq-demo-nana", "-F", "#{window_width}x#{window_height}").stdout)
      ui.open_agent(view, "nana")
      local shown = ("%dx%d\n"):format(vim.api.nvim_win_get_width(view.agent.win), vim.api.nvim_win_get_height(view.agent.win))
      local function size()
        return tmux("list-windows", "-t", "=hq-demo-nana", "-F", "#{window_width}x#{window_height}").stdout
      end
      vim.wait(3000, function() return size() == shown end, 50)
      h.eq(shown, size())
      h.lacks(tmux("list-clients", "-F", "#{client_flags}").stdout, "ignore-size")
    end)
  end },

  { "the close key puts the agent's terminal away and nothing else", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view, ui)
      ui.open_agent(view, "nana")
      local buf = view.agent.buf
      vim.wait(3000, function() return clients() == 2 end, 50)
      local close = local_map(buf, "n", "q")
      h.truthy(close, "the agent's terminal maps q")
      close.callback()
      h.eq(nil, view.agent)
      h.eq(false, vim.api.nvim_buf_is_valid(buf))
      h.eq(view.wins.board, vim.api.nvim_get_current_win())
      h.truthy(view.timer, "the view is still open")
      vim.wait(3000, function() return clients() == 1 end, 50)
      h.eq(1, clients(), "its client left")
      h.truthy(alive("hq-demo-nana"), "nana keeps running")
    end)
  end },

  { "the key that goes to the board puts the agent's terminal away too", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view, ui)
      ui.open_agent(view, "nana")
      h.truthy(local_map(view.agent.buf, "t", "<C-\\><C-l>"), "it is mapped while typing")
      ui.to_board(view)
      h.eq(nil, view.agent)
      h.eq(view.wins.board, vim.api.nvim_get_current_win())
    end)
  end },

  { "opening another agent replaces the one that was open", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana", "hq-demo-camilin" }, function(view, ui)
      ui.open_agent(view, "nana")
      local first = view.agent.buf
      ui.open_agent(view, "camilin")
      h.eq("camilin", view.agent.id)
      h.eq(false, vim.api.nvim_buf_is_valid(first))
    end)
  end },

  { "an open agent never blocks a message sent to it", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view, ui)
      ui.open_agent(view, "nana")
      vim.wait(3000, function() return clients() == 2 end, 50)
      h.eq(2, clients(), "the lead and the agent are attached")
      local sent = tmux("send-keys", "-t", "hq-demo-nana", "x")
      h.eq("", sent.stderr)
      h.eq(0, sent.code)
    end)
  end },

  { "enter on an agent that is off says so and opens nothing", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      goto_line(view, "Camilin")
      local said = notices(function() ui.select(view) end)
      h.eq({ { "leader: Camilin is not running.", vim.log.levels.INFO } }, said)
      h.eq(nil, view.agent)
      h.eq(2, #vim.api.nvim_tabpage_list_wins(view.tab))
    end)
  end },

  { "without the lead the left side says how to start the team", function()
    with_view({ "hq-demo-nana" }, function(view)
      h.eq(false, is_terminal(view.wins.lead))
      h.has(text(view.wins.lead), "Mauro is not running")
    end)
  end },

  { "an agent that starts later shows on the next refresh", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      h.has(h.line_with(lines(view), "Nana"), "off")
      start("hq-demo-nana")
      ui.refresh(view)
      h.has(h.line_with(lines(view), "Nana"), "working")
      h.eq(true, ui.open_agent(view, "nana"))
    end)
  end },

  { "the board says how many shells an agent keeps running", function()
    start("hq-demo-nana", claude("", "auto mode on · 2 shells · ↓ to manage"))
    start("hq-demo-camilin", claude("", "auto mode on · 1 shell · ↓ to manage"))
    with_view({ "hq-demo-mauro" }, function(view, ui)
      vim.wait(3000, function() return view.shells.nana == 2 and view.shells.camilin == 1 end, 50)
      h.has(h.line_with(lines(view), "Nana"), "· 2 shells")
      h.has(h.line_with(lines(view), "Camilin"), "· 1 shell")
      h.lacks(h.line_with(lines(view), "Mauro"), "shell")
      tmux("kill-session", "-t", "=hq-demo-nana")
      ui.refresh(view)
      h.eq(nil, view.shells.nana)
      h.lacks(h.line_with(lines(view), "Nana"), "shell")
    end)
  end },

  { "m and e tell the agent under the cursor its model and its effort", function()
    start("hq-demo-nana", claude())
    with_view({ "hq-demo-mauro" }, function(view, ui)
      local asked, select = {}, vim.ui.select
      vim.ui.select = function(choices, opts, on_choice)
        asked[#asked + 1] = { choices, opts.prompt }
        on_choice(opts.prompt:find("model", 1, true) and "sonnet" or "high")
      end
      vim.wait(2000, function() return screen_of("hq-demo-nana"):find("❯", 1, true) ~= nil end, 50)
      goto_line(view, "Nana")
      local said = notices(function(said)
        local ok, err = pcall(function()
          h.truthy(local_map(view.board_buf, "n", "m"), "the board maps m")
          h.truthy(local_map(view.board_buf, "n", "e"), "the board maps e")
          local_map(view.board_buf, "n", "m").callback()
          vim.wait(4000, function() return #said == 1 end, 50)
          local_map(view.board_buf, "n", "e").callback()
          vim.wait(4000, function() return #said == 2 end, 50)
        end)
        vim.ui.select = select
        if not ok then error(err, 0) end
      end)
      h.eq({ { view.config.models, "Nana · model" }, { view.config.efforts, "Nana · effort" } }, asked)
      h.eq({
        { "leader: Nana · model Sonnet 5.6", vim.log.levels.INFO },
        { "leader: Nana · effort high", vim.log.levels.INFO },
      }, said)
      h.lacks(screen_of("hq-demo-mauro"), "/model")
    end, { enter_ms = 50, answer_ms = 300 })
  end },

  { "nothing is typed over a menu or a question in the agent's terminal", function()
    start("hq-demo-nana", "printf '  Select model\\n  ❯ 2.  Opus 5.6\\n  enter to save · esc to cancel\\n'; exec cat")
    with_view({ "hq-demo-mauro" }, function(view, ui)
      vim.wait(2000, function() return screen_of("hq-demo-nana"):find("Select model", 1, true) ~= nil end, 50)
      local typed
      local said = notices(function() typed = ui.set(view, "nana", "model", "sonnet") end)
      h.eq(false, typed)
      h.has(said[1][1], "Nana has a menu or a question open")
      h.eq(vim.log.levels.WARN, said[1][2])
      vim.wait(300)
      h.lacks(screen_of("hq-demo-nana"), "/model")
    end, { enter_ms = 50, answer_ms = 100 })
  end },

  { "nothing is typed over a line that is half written", function()
    start("hq-demo-nana", claude("revisa el PR"))
    with_view({ "hq-demo-mauro" }, function(view, ui)
      vim.wait(2000, function() return screen_of("hq-demo-nana"):find("revisa el PR", 1, true) ~= nil end, 50)
      local typed
      local said = notices(function() typed = ui.set(view, "nana", "effort", "high") end)
      h.eq(false, typed)
      h.has(said[1][1], "Nana has a line half written")
      vim.wait(300)
      h.lacks(screen_of("hq-demo-nana"), "/effort")
    end, { enter_ms = 50, answer_ms = 100 })
  end },

  { "an agent that does not answer is said, and one that is off is not written to", function()
    start("hq-demo-nana", claude():gsub('"/model sonnet"', '"/never"'))
    with_view({ "hq-demo-mauro" }, function(view, ui)
      vim.wait(2000, function() return screen_of("hq-demo-nana"):find("❯", 1, true) ~= nil end, 50)
      local said = notices(function(said)
        h.eq(true, ui.set(view, "nana", "model", "sonnet"))
        vim.wait(4000, function() return #said == 1 end, 50)
        h.eq(false, ui.set(view, "camilin", "model", "sonnet"))
      end)
      h.has(said[1][1], "Nana did not answer to /model sonnet")
      h.eq(vim.log.levels.WARN, said[1][2])
      h.eq({ "leader: Camilin is not running.", vim.log.levels.INFO }, said[2])
    end, { enter_ms = 50, answer_ms = 300 })
  end },

  { "m and e do nothing away from an agent, or when turned off", function()
    start("hq-demo-nana", claude())
    with_view({ "hq-demo-mauro" }, function(view, ui)
      local asked, select = 0, vim.ui.select
      vim.ui.select = function() asked = asked + 1 end
      goto_line(view, "DMO-T03")
      ui.choose(view, "model")
      goto_line(view, "Nana")
      ui.choose(view, "effort")
      vim.ui.select = select
      h.eq(0, asked)
    end, { efforts = false })
  end },

  { "i on the board goes to the lead, and the lead can go back to the board", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      vim.api.nvim_set_current_win(view.wins.board)
      ui.to_lead(view)
      h.eq(view.wins.lead, vim.api.nvim_get_current_win())
      h.truthy(vim.fn.maparg("<C-\\><C-l>", "t") ~= "", "the lead's terminal has the key back to the board")
      ui.to_board(view)
      h.eq(view.wins.board, vim.api.nvim_get_current_win())
    end)
  end },

  { "the tab and the board carry the project's name", function()
    with_view({ "hq-demo-mauro" }, function(view)
      h.eq("demo · team", vim.api.nvim_tabpage_get_var(view.tab, "leader_title"))
      h.has(vim.api.nvim_buf_get_name(view.board_buf), "leader://demo")
    end)
  end },

  { "a view opened from inside Neovim never quits it", function()
    with_view({ "hq-demo-mauro" }, function(view)
      h.eq(false, view.standalone)
    end)
  end },

  { "enter on a task opens its detail and q closes it", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      goto_line(view, "DMO-T02")
      ui.select(view)
      local float = vim.api.nvim_get_current_win()
      h.truthy(vim.api.nvim_win_get_config(float).relative ~= "", "the detail floats")
      h.has(text(float), "Goal: keep the history.")
      vim.api.nvim_win_close(float, true)
    end)
  end },

  { "the board lists what is asked of me and follows the file", function()
    write_home("action-items.json", { ask("ai1", "nana", "Put the test key", true) })
    with_view({ "hq-demo-mauro" }, function(view, ui)
      h.has(h.line_with(lines(view), "Put the test key"), "Nana")
      write_home("action-items.json", { ask("ai1", "nana", "Put the test key", true), ask("ai2", "camilin", "Pick the palette", false) })
      ui.refresh(view)
      h.line_with(lines(view), "Pick the palette")
    end)
  end },

  { "enter on what was asked of me shows the steps and a box for my answer", function()
    write_home("action-items.json", { ask("ai1", "nana", "Put the test key", true) })
    with_view({ "hq-demo-mauro" }, function(view, ui)
      goto_line(view, "Put the test key")
      ui.select(view)
      h.truthy(view.ask, "the ask is open")
      h.eq("ai1", view.ask.id)
      h.eq(view.ask.input_win, vim.api.nvim_get_current_win())
      h.truthy(vim.api.nvim_win_get_config(view.ask.detail_win).relative ~= "", "the steps float")
      h.has(text(view.ask.detail_win), "Steps for ai1")
      h.eq(true, vim.bo[view.ask.input_buf].modifiable)
      h.has(vim.api.nvim_win_get_config(view.ask.input_win).title[1][1], "Your answer · <CR> sends · q closes")
      local steps, box = vim.api.nvim_win_get_config(view.ask.detail_win), vim.api.nvim_win_get_config(view.ask.input_win)
      h.truthy(box.row >= steps.row + steps.height + 2, "the box is under the steps")
    end, { settle = { "true" } })
  end },

  { "enter in the box sends my answer to who asked, and closes the ask", function()
    local said = vim.fn.tempname()
    local script = 'for a in "$@"; do echo "$a"; done >> "$0"; printf "[]" > "$5/action-items.json"'
    write_home("action-items.json", { ask("ai1", "nana", "Put the test key", true) })
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.open_ask(view, "ai1")
      local buf, detail = view.ask.input_buf, view.ask.detail_win
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "  Sí: guarda cada análisis,", "- pero solo el último se muestra.  " })
      for _, mode in ipairs({ "i", "n" }) do
        h.truthy(local_map(buf, mode, "<CR>"), "enter is mapped in mode " .. mode)
      end
      local_map(buf, "i", "<CR>").callback()
      h.eq(nil, view.ask)
      h.eq(false, vim.api.nvim_win_is_valid(detail))
      vim.wait(3000, function() return vim.fn.filereadable(said) == 1 and #vim.fn.readfile(said) == 6 end, 50)
      h.eq({
        "done",
        h.demo,
        "ai1",
        "--home",
        HOME,
        "--note=Sí: guarda cada análisis, - pero solo el último se muestra.",
      }, vim.fn.readfile(said))
      vim.wait(3000, function() return not table.concat(lines(view), "\n"):find("For you", 1, true) end, 50)
      for _, line in ipairs(lines(view)) do h.lacks(line, "For you") end
    end, { settle = { "sh", "-c", script, said } })
    vim.fn.delete(said)
  end },

  { "the close key sends what was written, and only closes an empty box", function()
    local said = vim.fn.tempname()
    write_home("action-items.json", { ask("ai1", "nana", "Put the test key", true) })
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.open_ask(view, "ai1")
      local_map(view.ask.input_buf, "n", "q").callback()
      h.eq(nil, view.ask)
      vim.wait(300)
      h.eq(0, vim.fn.filereadable(said))
      h.truthy(view.timer, "the view is still open")

      ui.open_ask(view, "ai1")
      local empty = notices(function() local_map(view.ask.input_buf, "i", "<CR>").callback() end)
      h.has(empty[1][1], "Write your answer first")
      h.truthy(view.ask, "an empty answer keeps the box open")

      vim.api.nvim_buf_set_lines(view.ask.input_buf, 0, -1, false, { "No lo guardes" })
      local_map(view.ask.input_buf, "n", "q").callback()
      h.eq(nil, view.ask)
      vim.wait(3000, function() return vim.fn.filereadable(said) == 1 end, 50)
      h.has(table.concat(vim.fn.readfile(said), " "), "done " .. h.demo .. " ai1")
      h.has(table.concat(vim.fn.readfile(said), " "), "--note=No lo guardes")
    end, { settle = { "sh", "-c", 'echo "$@" >> "$0"', said } })
    vim.fn.delete(said)
  end },

  { "what was written can be thrown away, and nothing is sent", function()
    local said = vim.fn.tempname()
    write_home("action-items.json", { ask("ai1", "nana", "Put the test key", true) })
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.open_ask(view, "ai1")
      vim.api.nvim_buf_set_lines(view.ask.input_buf, 0, -1, false, { "mejor no" })
      local_map(view.ask.input_buf, "i", "<C-c>").callback()
      h.eq(nil, view.ask)
      vim.wait(300)
      h.eq(0, vim.fn.filereadable(said))
      h.line_with(lines(view), "Put the test key")
      h.eq(false, ui.open_ask(view, "nope"))
    end, { settle = { "sh", "-c", 'echo "$@" >> "$0"', said } })
  end },

  { "a lead whose session ended is said, and comes back when it runs again", function()
    start("hq-demo-mauro", "echo bye; sleep 0.4")
    tmux("set-option", "-t", "hq-demo-mauro", "remain-on-exit", "on")
    with_view({ "hq-demo-nana" }, function(view, ui)
      vim.wait(2000, function()
        ui.refresh(view)
        return view.sessions.mauro ~= nil and view.sessions.mauro.ended == true
      end, 100)
      h.eq(true, view.sessions.mauro.ended)
      h.eq(false, is_terminal(view.wins.lead))
      h.has(text(view.wins.lead), "Mauro's session ended.")
      h.has(h.line_with(lines(view), "Mauro"), "ended")
      local said = notices(function() h.eq(false, ui.open_agent(view, "mauro")) end)
      h.has(said[1][1], "Mauro's session ended")

      tmux("kill-session", "-t", "=hq-demo-mauro")
      start("hq-demo-mauro")
      ui.refresh(view)
      h.truthy(is_terminal(view.wins.lead), "the lead is attached again")
      h.has(h.line_with(lines(view), "Mauro"), "working")
    end)
  end },

  { "a lead that was started again under the same name is attached again", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      local first = view.bufs.lead
      tmux("kill-session", "-t", "=hq-demo-mauro")
      vim.wait(3000, function() return vim.fn.jobwait({ vim.b[first].terminal_job_id }, 0)[1] ~= -1 end, 50)
      start("hq-demo-mauro")
      ui.refresh(view)
      h.truthy(view.bufs.lead ~= first, "a new terminal took its place")
      h.truthy(is_terminal(view.wins.lead), "and it is attached")
    end)
  end },

  { "d says I did it and x that I won't, and the board reads the answer", function()
    local said = vim.fn.tempname()
    local script = 'echo "$@" >> "$0"; printf "[]" > "$5/action-items.json"'
    write_home("action-items.json", { ask("ai1", "nana", "Put the test key", true) })
    with_view({ "hq-demo-mauro" }, function(view, ui)
      h.truthy(local_map(view.board_buf, "n", "d"), "the board maps d")
      h.truthy(local_map(view.board_buf, "n", "x"), "the board maps x")
      goto_line(view, "Put the test key")
      h.eq(true, ui.settle(view, "done"))
      vim.wait(3000, function() return #lines(view) > 0 and not table.concat(lines(view), "\n"):find("For you", 1, true) end, 50)
      h.eq({ ("done %s ai1 --home %s"):format(h.demo, HOME) }, vim.fn.readfile(said))
      for _, line in ipairs(lines(view)) do h.lacks(line, "For you") end

      write_home("action-items.json", { ask("ai2", "camilin", "Pick the palette", false) })
      ui.refresh(view)
      goto_line(view, "Pick the palette")
      h.eq(true, ui.settle(view, "dismissed"))
      vim.wait(3000, function() return #vim.fn.readfile(said) == 2 end, 50)
      h.eq(("dismiss %s ai2 --home %s"):format(h.demo, HOME), vim.fn.readfile(said)[2])

      goto_line(view, "DMO-T02")
      h.eq(false, ui.settle(view, "done"))
    end, { settle = { "sh", "-c", script, said } })
    vim.fn.delete(said)
  end },

  { "an answer that could not be given is said in a notice", function()
    local notify, notices = vim.notify, {}
    vim.notify = function(message) notices[#notices + 1] = message end
    write_home("action-items.json", { ask("ai1", "nana", "Put the test key", true) })
    local ok, err = pcall(with_view, { "hq-demo-mauro" }, function(view, ui)
      goto_line(view, "Put the test key")
      ui.settle(view, "done")
      vim.wait(3000, function() return #notices > 0 end, 50)
      h.has(notices[1] or "", "leader: no open ask ai1")
      h.line_with(lines(view), "Put the test key")
    end, { settle = { "sh", "-c", 'echo "leader: no open ask ai1" >&2; exit 1' } })
    vim.notify = notify
    if not ok then error(err, 0) end
  end },

  { "the board says who needs me in its terminal", function()
    write_home("leader-turns.json", { nana = { turn = "asking", at = "x", note = "Claude needs your permission" } })
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view)
      h.has(h.line_with(lines(view), "Nana"), "needs you")
    end)
  end },

  { "brackets move between boards", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.step(view, 1)
      h.has(lines(view)[1], "Next board")
      ui.step(view, 1)
      h.has(lines(view)[1], "Backlog")
      h.line_with(lines(view), "B1-T01")
    end)
  end },

  { "a board whose text was changed from outside is drawn again instead of failing", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      local before = lines(view)
      vim.bo[view.board_buf].modifiable = true
      vim.api.nvim_buf_set_lines(view.board_buf, 0, -1, false, {})
      ui.refresh(view)
      h.eq(before, lines(view))
      h.eq(false, vim.bo[view.board_buf].modifiable)
    end)
  end },

  { "the board follows the plan file", function()
    local copy = vim.fn.tempname()
    vim.fn.mkdir(copy .. "/.jsmhq", "p")
    for _, file in ipairs({ "config.json", "plan.json" }) do
      vim.fn.writefile(vim.fn.readfile(h.demo .. "/.jsmhq/" .. file), copy .. "/.jsmhq/" .. file)
    end
    local leader = require("leader")
    leader.setup({ tmux = TMUX, wake = false, interval = 60000 })
    local view = assert(leader.open(copy))
    local ui = require("leader.view")
    h.has(lines(view)[1], "1/5 done")
    local plan = table.concat(vim.fn.readfile(copy .. "/.jsmhq/plan.json"), "\n"):gsub('"in%-review"', '"done"')
    vim.fn.writefile(vim.split(plan, "\n"), copy .. "/.jsmhq/plan.json")
    ui.refresh(view)
    h.has(lines(view)[1], "2/5 done")
    ui.close(view)
    vim.cmd("silent! tabonly")
    vim.fn.delete(copy, "rf")
  end },

  { "escape leaves typing in the lead's terminal and never reaches the lead", function()
    with_view({ "hq-demo-mauro" }, function(view)
      local leave = local_map(view.bufs.lead, "t", "<Esc>")
      h.truthy(leave, "the lead's terminal maps <Esc> while typing")
      h.truthy(leave.callback, "it runs in Neovim instead of being sent on")
      h.eq(nil, local_map(view.board_buf, "t", "<Esc>"))
    end)
  end },

  { "the window keys move between the lead and the board", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view)
      vim.cmd.stopinsert()
      vim.api.nvim_set_current_win(view.wins.board)
      vim.cmd.normal("sh")
      h.eq(view.wins.lead, vim.api.nvim_get_current_win())
      vim.cmd.normal("sl")
      h.eq(view.wins.board, vim.api.nvim_get_current_win())
    end)
  end },

  { "landing on the lead does not start typing by itself", function()
    with_view({ "hq-demo-mauro" }, function(view)
      h.eq({}, vim.api.nvim_get_autocmds({ event = "WinEnter", buffer = view.bufs.lead }))
    end)
  end },

  { "q closes the view from any pane", function()
    for _, pane in ipairs({ "lead", "board" }) do
      with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view)
        local buf = vim.api.nvim_win_get_buf(view.wins[pane])
        local close = local_map(buf, "n", "q")
        h.truthy(close, pane .. " maps q")
        vim.api.nvim_set_current_win(view.wins[pane])
        close.callback()
        h.eq(nil, view.timer, pane .. " closed the view")
      end)
    end
  end },

  { "q also closes from a pane that shows a message", function()
    with_view({}, function(view)
      h.truthy(local_map(view.bufs.lead, "n", "q"), "the lead that is off maps q")
      h.truthy(local_map(view.bufs.lead, "n", "sl"), "and the window keys")
    end)
  end },

  { "the keys that cycle buffers do nothing in the view", function()
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view, ui)
      ui.open_agent(view, "nana")
      for _, buf in ipairs({ view.bufs.lead, view.agent.buf, view.board_buf }) do
        for _, key in ipairs({ "<S-h>", "<S-l>" }) do
          local quiet = local_map(buf, "n", key)
          h.truthy(quiet, key .. " is mapped in the pane")
          h.eq("<Nop>", quiet.rhs)
        end
      end
    end)
  end },

  { "the lead can still be interrupted with a real escape", function()
    start("hq-demo-mauro", "exec cat -v")
    with_view({}, function(view, ui)
      h.truthy(local_map(view.bufs.lead, "n", "<leader><Esc>"), "the lead maps the interrupt key")
      h.eq(nil, local_map(view.board_buf, "n", "<leader><Esc>"))
      h.eq(true, ui.interrupt(view))
      local function screen()
        return tmux("capture-pane", "-p", "-t", "=hq-demo-mauro:").stdout
      end
      vim.wait(3000, function() return screen():find("^[", 1, true) ~= nil end, 50)
      h.has(screen(), "^[")
    end)
  end },

  { "an agent's terminal can be typed into, like the lead's", function()
    start("hq-demo-nana", "exec cat -v")
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.open_agent(view, "nana")
      local buf = view.agent.buf
      h.eq({}, vim.api.nvim_get_autocmds({ event = "TermEnter", buffer = buf }))
      h.truthy(local_map(buf, "t", "<Esc>"), "escape leaves typing there too")
      h.truthy(local_map(buf, "n", "<leader><Esc>"), "and it can be interrupted")
      h.has(vim.api.nvim_win_get_config(view.agent.win).title[1][1], "Nana · i types · q closes")

      local job = vim.b[buf].terminal_job_id
      vim.api.nvim_chan_send(job, "/model opus")
      vim.wait(3000, function() return screen_of("hq-demo-nana"):find("/model opus", 1, true) ~= nil end, 50)
      h.has(screen_of("hq-demo-nana"), "/model opus")

      local_map(buf, "n", "<leader><Esc>").callback()
      vim.wait(3000, function() return screen_of("hq-demo-nana"):find("^[", 1, true) ~= nil end, 50)
      h.has(screen_of("hq-demo-nana"), "/model opus^[")
      h.lacks(screen_of("hq-demo-mauro"), "^[")
    end)
  end },

  { "the conversation of the lead moves with the page keys, the top and the bottom", function()
    start("hq-demo-mauro", "exec cat -v")
    with_view({}, function(view, ui)
      for _, key in ipairs({ "<C-u>", "<C-d>", "gg", "G", "k", "j", "<PageUp>", "<PageDown>" }) do
        h.truthy(local_map(view.bufs.lead, "n", key), "the lead maps " .. key)
        h.eq(nil, local_map(view.board_buf, "n", key), "the board keeps " .. key)
      end
      local sent = { up = "^[[5~", down = "^[[6~", top = "^[[1;5H", bottom = "^[[1;5F" }
      for _, how in ipairs({ "up", "down", "top", "bottom" }) do
        h.eq(true, ui.scroll(view, nil, how))
        vim.wait(3000, function() return screen_of("hq-demo-mauro"):find(sent[how], 1, true) ~= nil end, 50)
        h.has(screen_of("hq-demo-mauro"), sent[how])
      end
      local_map(view.bufs.lead, "n", "<C-u>").callback()
      vim.wait(3000, function() return select(2, screen_of("hq-demo-mauro"):gsub("%^%[%[5~", "")) == 2 end, 50)
      h.eq(2, select(2, screen_of("hq-demo-mauro"):gsub("%^%[%[5~", "")))
    end)
  end },

  { "single lines move with the wheel's own signal, one more on a quick turn", function()
    start("hq-demo-mauro", "exec cat -v")
    with_view({}, function(view, ui)
      local up, down = "^[[<64;10;5M", "^[[<65;10;5M"
      local function count(signal)
        return select(2, screen_of("hq-demo-mauro"):gsub("\n", ""):gsub(vim.pesc(signal), ""))
      end
      h.eq(true, ui.scroll(view, nil, "line_up"))
      vim.wait(3000, function() return count(up) == 1 end, 50)
      h.eq(1, count(up))
      ui.scroll(view, nil, "line_up", 2)
      vim.wait(3000, function() return count(up) == 3 end, 50)
      h.eq(3, count(up))
      ui.scroll(view, nil, "line_down")
      vim.wait(3000, function() return count(down) == 2 end, 50)
      h.eq(2, count(down), "the first one after a quick turn is dropped by Claude Code")
      h.eq(3, count(up))
      vim.wait(1500)
      ui.scroll(view, nil, "line_up")
      vim.wait(3000, function() return count(up) == 4 end, 50)
      vim.wait(200)
      h.eq(4, count(up), "a slow turn is not a bounce")
    end)
  end },

  { "k and j move the cursor inside the screen and the conversation at its edges", function()
    start("hq-demo-mauro", "printf 'a\\nb\\nc\\nd\\n'; exec cat -v")
    with_view({}, function(view)
      vim.cmd.stopinsert()
      vim.api.nvim_set_current_win(view.wins.lead)
      vim.wait(3000, function() return text(view.wins.lead):find("d", 1, true) ~= nil end, 50)
      local function wheels()
        return select(2, screen_of("hq-demo-mauro"):gsub("%^%[%[<6", ""))
      end
      local top = vim.fn.line("w0")
      vim.api.nvim_win_set_cursor(view.wins.lead, { top + 2, 0 })
      local_map(view.bufs.lead, "n", "k").callback()
      h.eq(top + 1, vim.api.nvim_win_get_cursor(view.wins.lead)[1])
      vim.wait(200)
      h.eq(0, wheels(), "inside the screen nothing is sent")
      vim.api.nvim_win_set_cursor(view.wins.lead, { top, 0 })
      local_map(view.bufs.lead, "n", "k").callback()
      vim.wait(3000, function() return wheels() == 1 end, 50)
      h.eq(1, wheels())
      h.eq(top, vim.api.nvim_win_get_cursor(view.wins.lead)[1])
    end)
  end },

  { "an open agent's conversation moves the same way, and only its own", function()
    start("hq-demo-nana", "exec cat -v")
    start("hq-demo-mauro", "exec cat -v")
    with_view({}, function(view, ui)
      ui.open_agent(view, "nana")
      h.truthy(local_map(view.agent.buf, "n", "<C-u>"), "the agent's terminal maps <C-u>")
      local_map(view.agent.buf, "n", "<C-u>").callback()
      vim.wait(3000, function() return screen_of("hq-demo-nana"):find("^[[5~", 1, true) ~= nil end, 50)
      h.has(screen_of("hq-demo-nana"), "^[[5~")
      h.lacks(screen_of("hq-demo-mauro"), "^[[5~")
      h.eq(false, ui.scroll(view, "camilin", "up"))
      h.eq(false, ui.scroll(view, "nana", "sideways"))
    end)
  end },

  { "the wheel is let through only while the cursor is in a terminal of the view", function()
    vim.wait(100)
    local before = vim.o.mouse
    vim.o.mouse = ""
    local ok, err = pcall(with_view, { "hq-demo-mauro", "hq-demo-nana" }, function(view, ui)
      local function mouse_is(wanted)
        vim.wait(1000, function() return vim.o.mouse == wanted end, 20)
        return vim.o.mouse
      end
      h.truthy(local_map(view.bufs.lead, "n", "<ScrollWheelUp>"), "the wheel is mapped when not typing")
      vim.api.nvim_set_current_win(view.wins.lead)
      h.eq("a", mouse_is("a"))
      vim.api.nvim_set_current_win(view.wins.board)
      h.eq("", mouse_is(""))
      ui.open_agent(view, "nana")
      h.eq("a", mouse_is("a"))
      ui.to_board(view)
      h.eq("", mouse_is(""))
      vim.api.nvim_set_current_win(view.wins.lead)
      h.eq("a", mouse_is("a"))
      ui.close(view)
      h.eq("", mouse_is(""))
    end)
    vim.o.mouse = before
    if not ok then error(err, 0) end
  end },

  { "with the wheel turned off the mouse setting is never touched", function()
    vim.wait(100)
    local before = vim.o.mouse
    vim.o.mouse = ""
    local ok, err = pcall(with_view, { "hq-demo-mauro" }, function(view)
      vim.api.nvim_set_current_win(view.wins.lead)
      vim.wait(200)
      h.eq("", vim.o.mouse)
      h.eq(nil, local_map(view.bufs.lead, "n", "<ScrollWheelUp>"))
      h.eq(nil, local_map(view.bufs.lead, "n", "<C-u>"))
      h.truthy(local_map(view.bufs.lead, "n", "sl"), "the other keys stay")
    end, { wheel = false, scroll = false })
    vim.o.mouse = before
    if not ok then error(err, 0) end
  end },

  { "the board starts with the review of a pull request, and Enter opens it in the project's folder", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      h.has(lines(view)[1], "Review PR")
      h.has(lines(view)[1], "<CR> picks one")
      h.eq("review", view.items[1].kind)
      h.has(lines(view)[3], "Demo board")
      vim.api.nvim_set_current_win(view.wins.board)
      vim.api.nvim_win_set_cursor(view.wins.board, { 1, 0 })
      ui.select(view)
      local shown = assert(view.review, "the review is open")
      h.eq(shown.win, vim.api.nvim_get_current_win())
      h.eq("editor", vim.api.nvim_win_get_config(shown.win).relative)
      vim.wait(3000, function() return text(shown.win):find("which one?", 1, true) ~= nil end, 50)
      h.has(text(shown.win), "in " .. vim.uv.fs_realpath(h.demo))
      h.truthy(local_map(shown.buf, "t", "<C-\\><C-l>"), "the key to the board is kept")
      h.has(lines(view)[1], "running")
    end, { review = { "sh", "-c", "echo in $(pwd -P); printf 'which one? '; read n; echo reviewing $n; read go" } })
  end },

  { "escape stops typing in the review, and goes to the diff's editor while one is open", function()
    local bin = vim.fn.tempname()
    vim.fn.mkdir(bin, "p")
    vim.uv.fs_symlink(vim.fn.exepath("cat"), bin .. "/nvim")
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.open_review(view)
      local buf, job = view.review.buf, vim.b[view.review.buf].terminal_job_id
      local escape = assert(local_map(buf, "t", "<Esc>"), "escape is mapped in the review").callback
      vim.wait(3000, function() return text(view.review.win):find("which one?", 1, true) ~= nil end, 50)
      escape()
      vim.wait(300)
      h.lacks(text(view.review.win), "^[")
      vim.fn.chansend(job, "7\n")
      vim.wait(3000, function() return text(view.review.win):find("diff open", 1, true) ~= nil end, 50)
      vim.wait(300)
      escape()
      vim.wait(3000, function() return text(view.review.win):find("^[", 1, true) ~= nil end, 50)
      h.has(text(view.review.win), "^[")
    end, { review = { "sh", "-c", "printf 'which one? '; read n; echo diff open; " .. bin .. "/nvim -v" } })
    vim.fn.delete(bin, "rf")
  end },

  { "going to the board puts the review away and it keeps running; Enter goes back to it", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.open_review(view)
      local buf, job = view.review.buf, vim.b[view.review.buf].terminal_job_id
      vim.wait(3000, function() return text(view.review.win):find("which one?", 1, true) ~= nil end, 50)
      local_map(buf, "t", "<C-\\><C-l>").callback()
      h.eq(view.wins.board, vim.api.nvim_get_current_win())
      h.eq(nil, view.review.win, "its window is away")
      h.eq(-1, vim.fn.jobwait({ job }, 0)[1], "what runs in it goes on")
      h.has(lines(view)[1], "running · <CR> returns")
      vim.api.nvim_win_set_cursor(view.wins.board, { 1, 0 })
      ui.select(view)
      h.eq(buf, view.review.buf, "the same review")
      h.eq(buf, vim.api.nvim_win_get_buf(view.review.win))
      vim.fn.chansend(job, "92\n")
      vim.wait(3000, function() return text(view.review.win):find("reviewing 92", 1, true) ~= nil end, 50)
      h.has(text(view.review.win), "reviewing 92")
    end, { review = { "sh", "-c", "printf 'which one? '; read n; echo reviewing $n; read go" } })
  end },

  { "a review that ends well closes by itself, back on the board", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.open_review(view)
      local buf, job = view.review.buf, vim.b[view.review.buf].terminal_job_id
      vim.fn.chansend(job, "\n")
      vim.wait(3000, function() return view.review == nil end, 50)
      h.eq(nil, view.review)
      h.eq(false, vim.api.nvim_buf_is_valid(buf))
      h.eq(view.wins.board, vim.api.nvim_get_current_win())
      h.has(lines(view)[1], "<CR> picks one")
    end, { review = { "sh", "-c", "read n" } })
  end },

  { "a review that fails stays to be read, and the next one starts afresh", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      ui.open_review(view)
      local buf, win = view.review.buf, view.review.win
      vim.wait(3000, function() return vim.fn.jobwait({ vim.b[buf].terminal_job_id }, 0)[1] ~= -1 end, 50)
      vim.wait(300)
      h.eq(buf, view.review and view.review.buf, "it stays")
      h.has(text(win), "review-pr is not on your PATH")
      h.has(lines(view)[1], "<CR> picks one")
      ui.to_board(view)
      ui.open_review(view)
      h.truthy(view.review.buf ~= buf, "a new terminal")
      h.eq(false, vim.api.nvim_buf_is_valid(buf))
    end, { review = { "sh", "-c", "echo review-pr is not on your PATH; exit 1" } })
  end },

  { "an agent's terminal and the review are never open together, and closing the view ends the review", function()
    local job
    with_view({ "hq-demo-mauro", "hq-demo-nana" }, function(view, ui)
      ui.open_review(view)
      job = vim.b[view.review.buf].terminal_job_id
      ui.open_agent(view, "nana")
      h.eq(nil, view.review.win)
      h.truthy(view.agent)
      ui.open_review(view)
      h.eq(nil, view.agent)
      h.truthy(view.review.win)
    end, { review = { "sh", "-c", "read n" } })
    h.truthy(vim.fn.jobwait({ job }, 1000)[1] ~= -1, "the review ended with the view")
  end },

  { "the pull requests to review are listed under the agents, and Enter reviews the one under the cursor", function()
    write_home("leader-reviews.json", { at = os.time(), reviews = {
      { number = 93, title = "[DMO-T02] feat(db): keep every lamp", taskId = "DMO-T02", branch = "feat/nana-a", state = "ready", after = {} },
      { number = 94, title = "[DMO-T03] feat(ui): show the lamps", taskId = "DMO-T03", branch = "feat/camilin-b", state = "wait", after = { { number = 93, why = "its task needs DMO-T02" } } },
    } })
    with_view({ "hq-demo-mauro" }, function(view, ui)
      local all = lines(view)
      local head = select(2, h.line_with(all, "Pull requests"))
      h.truthy(head > select(2, h.line_with(all, "Agents")))
      h.lacks(all[head], "ago")
      h.has(all[head + 1], "#93")
      h.has(all[head + 2], "after #93")
      h.eq({ kind = "pr", id = 94 }, view.items[head + 2])
      vim.api.nvim_set_current_win(view.wins.board)
      vim.api.nvim_win_set_cursor(view.wins.board, { head + 2, 0 })
      ui.select(view)
      local shown = assert(view.review, "the review is open")
      vim.wait(3000, function() return text(shown.win):find("reviewing", 1, true) ~= nil end, 50)
      h.has(text(shown.win), "reviewing . 94")
      ui.to_board(view)
      vim.api.nvim_win_set_cursor(view.wins.board, { head + 1, 0 })
      local said = notices(function() ui.select(view) end)
      h.eq(shown.buf, view.review.buf, "the review that runs is shown, not a second one")
      h.eq(1, #said)
      h.has(said[1][1], "already running")
    end, { review = { "sh", "-c", 'echo reviewing "$@"; read go', "leader-review" } })
  end },

  { "the order goes away with the pull requests, and an old reading says so", function()
    write_home("leader-reviews.json", { at = os.time() - 600, reviews = { { number = 93, title = "feat: a", state = "ready", after = {} } } })
    with_view({ "hq-demo-mauro" }, function(view, ui)
      h.has(lines(view)[select(2, h.line_with(lines(view), "Pull requests"))], "read 10m ago")
      write_home("leader-reviews.json", { at = os.time(), reviews = {} })
      ui.refresh(view)
      for _, line in ipairs(lines(view)) do h.lacks(line, "Pull requests") end
    end)
  end },

  { "without a review command the board has no such line", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      h.lacks(lines(view)[1], "Review PR")
      h.eq(false, ui.open_review(view))
      h.eq(nil, view.review)
    end)
  end },

  { "interrupting an agent that is off does nothing", function()
    with_view({ "hq-demo-mauro" }, function(view, ui)
      h.eq(false, ui.interrupt(view, "nana"))
    end)
  end },

  { "interrupting a lead that is off does nothing", function()
    with_view({ "hq-demo-nana" }, function(view, ui)
      h.eq(false, ui.interrupt(view))
    end)
  end },

  { "the keys can be changed or turned off", function()
    start("hq-demo-mauro")
    local leader = require("leader")
    local defaults = vim.deepcopy(leader.config)
    leader.setup({ tmux = TMUX, wake = false, interval = 60000, leave = false, interrupt = false, move = false, quiet = {}, close = "Q" })
    local view = assert(leader.open(h.demo))
    local ok, err = pcall(function()
      h.eq(nil, local_map(view.bufs.lead, "t", "<Esc>"))
      h.eq(nil, local_map(view.bufs.lead, "n", "<leader><Esc>"))
      h.eq(nil, local_map(view.bufs.lead, "n", "sh"))
      h.eq(nil, local_map(view.bufs.lead, "n", "<S-h>"))
      h.eq(nil, local_map(view.bufs.lead, "n", "q"))
      h.truthy(local_map(view.bufs.lead, "n", "Q"), "the close key follows the option")
    end)
    require("leader.view").close(view)
    leader.config = defaults
    stop_server()
    vim.cmd("silent! tabonly")
    if not ok then error(err, 0) end
  end },

  { "closing the view leaves the agents running", function()
    start("hq-demo-mauro")
    start("hq-demo-nana")
    local leader = require("leader")
    leader.setup({ tmux = TMUX, wake = false, interval = 60000 })
    local view = assert(leader.open(h.demo))
    local ui = require("leader.view")
    local tab = view.tab
    ui.close(view)
    h.eq(false, vim.api.nvim_tabpage_is_valid(tab) and #vim.api.nvim_tabpage_list_wins(tab) == 2)
    h.eq(nil, view.timer)
    vim.wait(300)
    h.truthy(alive("hq-demo-mauro"), "the lead keeps running")
    h.truthy(alive("hq-demo-nana"), "nana keeps running")
    stop_server()
  end },

  { "opening the view wakes the team, and the lead's side says so", function()
    local log = vim.fn.tempname()
    local script = ('printf "%%s\\n" "$@" > %s; sleep 0.3; echo "engine: started"'):format(log)
    local leader = require("leader")
    leader.setup({ tmux = TMUX, wake = { "sh", "-c", script, "wake", "up" }, interval = 60000 })
    local view = assert(leader.open(h.demo))
    local ui = require("leader.view")
    local ok, err = pcall(function()
      h.eq(true, view.waking)
      h.has(text(view.wins.lead), "Waking the team")
      h.eq(false, ui.wake(view), "it is not woken twice at once")
      h.truthy(vim.wait(3000, function() return not view.waking end), "waking never ended")
      h.eq({ "up", h.demo }, vim.fn.readfile(log))
      h.has(text(view.wins.lead), "Press w on the board to wake the team")
      h.truthy(local_map(view.board_buf, "n", "w"), "w wakes the team again")
    end)
    pcall(ui.close, view)
    leader.setup({ wake = false })
    stop_server()
    vim.cmd("silent! tabonly")
    if not ok then error(err, 0) end
  end },

  { "the lead that wakes up is attached and ready to type", function()
    local command = table.concat(TMUX, " ") .. " new-session -d -s hq-demo-mauro -x 100 -y 30 'while :; do echo tick-lead; sleep 1; done'"
    local leader = require("leader")
    leader.setup({ tmux = TMUX, wake = { "sh", "-c", command, "wake" }, interval = 60000 })
    local view = assert(leader.open(h.demo))
    local ui = require("leader.view")
    local ok, err = pcall(function()
      h.truthy(vim.wait(3000, function() return not view.waking end), "waking never ended")
      h.eq(true, is_terminal(view.wins.lead))
      h.eq(view.wins.lead, vim.api.nvim_get_current_win())
    end)
    pcall(ui.close, view)
    leader.setup({ wake = false })
    stop_server()
    vim.cmd("silent! tabonly")
    if not ok then error(err, 0) end
  end },

  { "who could not wake is said once, in a notice", function()
    local said = {}
    local notify = vim.notify
    vim.notify = function(message, level) said[#said + 1] = { message, level } end
    local script = 'echo "engine: started"; echo "Nana: failed (sbx did not answer)"; exit 2'
    local leader = require("leader")
    leader.setup({ tmux = TMUX, wake = { "sh", "-c", script, "wake" }, interval = 60000 })
    local view = assert(leader.open(h.demo))
    local ui = require("leader.view")
    local ok, err = pcall(function()
      h.truthy(vim.wait(3000, function() return not view.waking end), "waking never ended")
      h.eq({ { "leader: Nana: failed (sbx did not answer)", vim.log.levels.WARN } }, said)
      said = {}
      view.config.wake = { "/nonexistent/leader" }
      h.eq(false, ui.wake(view))
      h.has(said[1][1], "could not run /nonexistent/leader")
    end)
    vim.notify = notify
    pcall(ui.close, view)
    leader.setup({ wake = false })
    stop_server()
    vim.cmd("silent! tabonly")
    if not ok then error(err, 0) end
  end },

  { "a view told not to wake anyone starts nothing", function()
    with_view({}, function(view, ui)
      h.eq(nil, view.waking)
      h.eq(false, ui.wake(view))
      h.has(text(view.wins.lead), "Mauro is not running")
      h.lacks(text(view.wins.lead), "Waking")
    end)
  end },
}
