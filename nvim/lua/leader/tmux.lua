local M = {}

local function command(config, ...)
  return vim.list_extend(vim.deepcopy(config.tmux), { ... })
end

---Reads `session<TAB>last activity<TAB>ended` lines into the seconds since each session
---last wrote, and whether its program ended and only its last screen is kept.
---@param output string
---@param now integer
---@return table<string, { age: integer, ended: boolean? }>
function M.parse(output, now)
  local sessions = {}
  for line in output:gmatch("[^\n]+") do
    local name, activity, dead = line:match("^(.-)\t(%d+)\t?(%d*)$")
    if name then
      local age = math.max(0, now - tonumber(activity))
      if not sessions[name] or age < sessions[name].age then
        sessions[name] = { age = age, ended = dead == "1" or nil }
      end
    end
  end
  return sessions
end

---The tmux sessions that exist right now.
---@param config table
---@return table<string, { age: integer }>
function M.running(config)
  local argv = command(config, "list-windows", "-a", "-F", "#{session_name}\t#{window_activity}\t#{pane_dead}")
  local ok, job = pcall(vim.system, argv, { text = true })
  if not ok then
    return {}
  end
  local result = job:wait(2000)
  if result.code ~= 0 then
    return {}
  end
  return M.parse(result.stdout or "", os.time())
end

---The session of an agent: the first prefix that has one, or the name it will get.
---@param config table
---@param project_id string
---@param agent_id string
---@param running table
---@return string
function M.session(config, project_id, agent_id, running)
  for _, prefix in ipairs(config.prefixes) do
    local name = ("%s-%s-%s"):format(prefix, project_id, agent_id)
    if running[name] then
      return name
    end
  end
  return ("%s-%s-%s"):format(config.prefixes[1], project_id, agent_id)
end

---The agents of a team that have a session, by id.
---@param config table
---@param project_id string
---@param team table[]
---@param running table
---@return table<string, { age: integer, name: string, ended: boolean? }>
function M.agents(config, project_id, team, running)
  local agents = {}
  for _, agent in ipairs(team) do
    local name = M.session(config, project_id, agent.id, running)
    if running[name] then
      agents[agent.id] = { age = running[name].age, name = name, ended = running[name].ended }
    end
  end
  return agents
end

---The command that shows a session in a terminal, at the size of that terminal.
---The session's window follows the terminal, so its last lines, where Claude Code draws its
---prompt and its menus, are always on screen. A client that ignores the size shows the top
---left corner of a bigger window instead, and a menu opened there is never seen.
---It is never attached read-only: tmux refuses `send-keys` from outside while the last
---client to attach is read-only, and that is how messages reach an agent.
---@param config table
---@param name string
---@return string[]
function M.attach(config, name)
  local argv = vim.list_extend({ "env", "-u", "TMUX" }, command(config, "attach-session"))
  return vim.list_extend(argv, { "-t", "=" .. name })
end

local function rows(screen)
  local found = {}
  for line in (screen or ""):gmatch("[^\n]+") do
    line = line:gsub("%s+$", "")
    if line ~= "" then
      found[#found + 1] = line
    end
  end
  return found
end

local function is_rule(line)
  return line ~= nil and #line >= 30 and line:gsub("─", "") == ""
end

local function footer_start(lines)
  for index = #lines, 1, -1 do
    if is_rule(lines[index]) then
      return index + 1
    end
  end
  return nil
end

---What a session shows right now, as text. With `on_done` it does not wait: the text is
---handed to it later.
---@param config table
---@param name string
---@param on_done fun(screen: string)?
---@return string? screen
function M.screen(config, name, on_done)
  local argv = command(config, "capture-pane", "-p", "-t", "=" .. name .. ":")
  local function text(result)
    return result.code == 0 and (result.stdout or "") or ""
  end
  if on_done then
    local ok = pcall(vim.system, argv, { text = true }, vim.schedule_wrap(function(result)
      on_done(text(result))
    end))
    if not ok then
      on_done("")
    end
    return nil
  end
  local ok, job = pcall(vim.system, argv, { text = true })
  return ok and text(job:wait(2000)) or ""
end

---How many shells Claude Code says it keeps running in the background: the `2 shells` of
---the line under its prompt.
---@param screen string
---@return integer
function M.shells(screen)
  local lines = rows(screen)
  local first = footer_start(lines)
  for index = first or (#lines + 1), #lines do
    local count = lines[index]:match("(%d+) shells?%f[%W]") or lines[index]:match("(%d+) shells?$")
    if count then
      return tonumber(count)
    end
  end
  return 0
end

---What is written at Claude Code's prompt: "" when it is empty, and nil when no prompt
---shows because a menu or a question takes its place.
---@param screen string
---@return string? typed
function M.prompt(screen)
  local lines = rows(screen)
  local first = footer_start(lines)
  if not first or #lines - first > 2 then
    return nil
  end
  local line = lines[first - 2]
  if not line or not is_rule(lines[first - 3]) or line:sub(1, #"❯") ~= "❯" then
    return nil
  end
  local typed = vim.trim((line:sub(#"❯" + 1):gsub("\194\160", " ")))
  return typed:match('^Try "') and "" or typed
end

---What Claude Code answered to `/model` or `/effort`: the model or the effort it now uses.
---@param screen string
---@param what "model"|"effort"
---@return string? value
function M.answer(screen, what)
  local lines = rows(screen)
  for index = #lines, 1, -1 do
    local value
    if what == "model" then
      value = lines[index]:match("Set model to (.-) and saved") or lines[index]:match("Set model to (.+)$")
    else
      value = lines[index]:match("Set effort level to (%w+)")
    end
    if value then
      return value
    end
  end
  return nil
end

---The command that sends one key to a session, as if it were typed there.
---@param config table
---@param name string
---@param key string a tmux key name, e.g. "Escape"
---@return string[]
function M.send_command(config, name, key)
  return command(config, "send-keys", "-t", "=" .. name .. ":", key)
end

---Sends one key to a session.
---@param config table
---@param name string
---@param key string
---@return boolean sent
function M.send(config, name, key)
  local ok, job = pcall(vim.system, M.send_command(config, name, key), { text = true })
  return ok and job:wait(2000).code == 0
end

---The command that writes text at a session's prompt, exactly as given, without Enter.
---@param config table
---@param name string
---@param text string
---@return string[]
function M.write_command(config, name, text)
  return command(config, "send-keys", "-t", "=" .. name .. ":", "-l", "--", text)
end

---Writes text at a session's prompt, without Enter.
---@param config table
---@param name string
---@param text string
---@return boolean written
function M.write(config, name, text)
  local ok, job = pcall(vim.system, M.write_command(config, name, text), { text = true })
  return ok and job:wait(2000).code == 0
end

return M
