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

return M
