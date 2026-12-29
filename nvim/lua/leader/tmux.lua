local M = {}

local function command(config, ...)
  return vim.list_extend(vim.deepcopy(config.tmux), { ... })
end

---Reads `session<TAB>last activity` lines into the seconds since each session last wrote.
---@param output string
---@param now integer
---@return table<string, { age: integer }>
function M.parse(output, now)
  local sessions = {}
  for line in output:gmatch("[^\n]+") do
    local name, activity = line:match("^(.-)\t(%d+)$")
    if name then
      local age = math.max(0, now - tonumber(activity))
      if not sessions[name] or age < sessions[name].age then
        sessions[name] = { age = age }
      end
    end
  end
  return sessions
end

---The tmux sessions that exist right now.
---@param config table
---@return table<string, { age: integer }>
function M.running(config)
  local argv = command(config, "list-windows", "-a", "-F", "#{session_name}\t#{window_activity}")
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
---@return table<string, { age: integer, name: string }>
function M.agents(config, project_id, team, running)
  local agents = {}
  for _, agent in ipairs(team) do
    local name = M.session(config, project_id, agent.id, running)
    if running[name] then
      agents[agent.id] = { age = running[name].age, name = name }
    end
  end
  return agents
end

---The command that shows a session in a terminal.
---A watched session never resizes the agent's own window. It is not attached read-only:
---tmux refuses `send-keys` from outside while the last client to attach is read-only, and
---that is how messages reach an agent. The view keeps the pane from being typed into.
---@param config table
---@param name string
---@param watch boolean
---@return string[]
function M.attach(config, name, watch)
  local argv = vim.list_extend({ "env", "-u", "TMUX" }, command(config, "attach-session"))
  if watch then
    vim.list_extend(argv, { "-f", "ignore-size" })
  end
  return vim.list_extend(argv, { "-t", "=" .. name })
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

return M
