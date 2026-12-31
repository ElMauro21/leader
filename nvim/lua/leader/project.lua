local M = {}

local uv = vim.uv

local function config_path(root)
  return root .. "/.jsmhq/config.json"
end

local function plan_path(root)
  return root .. "/.jsmhq/plan.json"
end

local function read_json(path)
  local file = io.open(path, "r")
  if not file then
    return nil, "missing"
  end
  local text = file:read("*a")
  file:close()
  local ok, decoded = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(decoded) ~= "table" then
    return nil, "invalid"
  end
  return decoded
end

---Finds the project that holds `start`: the nearest folder upwards with `.jsmhq/config.json`.
---@param start string
---@return string? root
function M.find(start)
  local dir = vim.fs.normalize(vim.fn.fnamemodify(start, ":p"))
  while true do
    if uv.fs_stat(config_path(dir)) then
      return dir
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir then
      return nil
    end
    dir = parent
  end
end

---A value that changes whenever the team or the plan file changes.
---@param root string
---@return string
function M.stamp(root)
  local parts = {}
  for _, path in ipairs({ config_path(root), plan_path(root) }) do
    local stat = uv.fs_stat(path)
    parts[#parts + 1] = stat and ("%d.%d.%d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size) or "-"
  end
  return table.concat(parts, "|")
end

---Reads the team and the plan of a project.
---A plan caught half written keeps the boards of `previous` and sets `plan_error`.
---@param root string
---@param previous table? the last project loaded from the same root
---@return table? project
---@return string? error
function M.load(root, previous)
  local config, reason = read_json(config_path(root))
  if not config then
    return nil, ("%s is %s"):format(config_path(root), reason)
  end
  local described = config.project or {}
  local project = {
    root = root,
    id = described.id or vim.fs.basename(root),
    name = described.name or described.id or vim.fs.basename(root),
    repo = described.repo,
    team = {},
    boards = {},
    tasks = {},
  }
  for _, agent in ipairs(config.team or {}) do
    project.team[#project.team + 1] = {
      id = agent.id,
      name = agent.name or agent.id,
      role = agent.role or "",
      lead = agent.isLead == true,
      mode = agent.mode,
      color = agent.color,
    }
  end

  local plan, plan_reason = read_json(plan_path(root))
  if plan then
    project.boards = plan.boards or {}
    project.tasks = plan.tasks or {}
  elseif plan_reason == "invalid" then
    project.plan_error = plan_path(root) .. " could not be read"
    if previous then
      project.boards, project.tasks = previous.boards, previous.tasks
    end
  end
  return project
end

---What waits for the user: what the agents asked for, whoever can't go on first and then
---the oldest, and the agents that ask something in their own terminal.
---@param home string the folder the engine keeps for the project
---@return { asks: table[], asking: table<string, string> }
function M.needs(home)
  local open = {}
  for _, ask in ipairs(read_json(home .. "/action-items.json") or {}) do
    if type(ask) == "table" and ask.status == "open" and ask.id then
      open[#open + 1] = ask
    end
  end
  table.sort(open, function(a, b)
    if (a.waiting == true) ~= (b.waiting == true) then
      return a.waiting == true
    end
    return tostring(a.at) < tostring(b.at)
  end)
  local needs = { asks = {}, asking = {}, reviews = {} }
  local limits = (read_json(home .. "/leader-usage.json") or {}).rate_limits
  if type(limits) == "table" then
    local usage = {}
    for name, key in pairs({ session = "five_hour", week = "seven_day" }) do
      local window = limits[key]
      if type(window) == "table" and tonumber(window.used_percentage) then
        usage[name] = { used = tonumber(window.used_percentage), resets_at = tonumber(window.resets_at) }
      end
    end
    if next(usage) then
      needs.usage = usage
    end
  end
  local kept = read_json(home .. "/leader-reviews.json")
  if type(kept) == "table" and type(kept.reviews) == "table" then
    needs.reviews_at = tonumber(kept.at)
    for _, review in ipairs(kept.reviews) do
      if type(review) == "table" and tonumber(review.number) then
        local after = {}
        for _, before in ipairs(type(review.after) == "table" and review.after or {}) do
          if type(before) == "table" and tonumber(before.number) then
            after[#after + 1] = { number = tonumber(before.number), why = tostring(before.why or "") }
          end
        end
        needs.reviews[#needs.reviews + 1] = {
          number = tonumber(review.number),
          title = tostring(review.title or ""),
          task = type(review.taskId) == "string" and review.taskId or nil,
          state = tostring(review.state or "wait"),
          after = after,
        }
      end
    end
  end
  for _, ask in ipairs(open) do
    needs.asks[#needs.asks + 1] = {
      id = ask.id,
      from = ask.fromId,
      task = ask.taskId,
      title = ask.title or "",
      details = ask.details or "",
      waiting = ask.waiting == true,
    }
  end
  for agent_id, turn in pairs(read_json(home .. "/leader-turns.json") or {}) do
    if type(agent_id) == "string" and type(turn) == "table" and turn.turn == "asking" then
      needs.asking[agent_id] = turn.note or "It needs you in its terminal."
    end
  end
  return needs
end

return M
