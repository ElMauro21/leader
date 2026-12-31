local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root .. "/nvim")

local leader = require("leader")
local project = require("leader.project")
local board = require("leader.board")
local tmux = require("leader.tmux")

local start = (_G.arg and _G.arg[1] and _G.arg[1] ~= "") and vim.fn.expand(_G.arg[1]) or vim.fn.getcwd()
local found = project.find(start)
if not found then
  io.stderr:write(("leader: no .jsmhq/config.json found from %s upwards\n"):format(start))
  os.exit(1)
end
local loaded, err = project.load(found)
if not loaded then
  io.stderr:write("leader: " .. err .. "\n")
  os.exit(1)
end

local columns = tonumber(vim.env.COLUMNS) or 80
local needs = project.needs(leader.config.homes .. "/" .. loaded.id)
local sessions = tmux.agents(leader.config, loaded.id, loaded.team, tmux.running(leader.config))
local shells = {}
for agent_id, session in pairs(sessions) do
  shells[agent_id] = tmux.shells(tmux.screen(leader.config, session.name))
end
local out = board.render(loaded, {
  asks = needs.asks,
  asking = needs.asking,
  usage = needs.usage,
  reviews = needs.reviews,
  reviews_age = needs.reviews_at and math.max(0, os.time() - needs.reviews_at) or nil,
  width = math.min(columns, 100),
  board_id = _G.arg and _G.arg[2],
  sessions = sessions,
  shells = shells,
  working_seconds = leader.config.working_seconds,
})
table.remove(out.lines)
table.remove(out.lines)
io.stdout:write(table.concat(out.lines, "\n") .. "\n")
os.exit(0)
