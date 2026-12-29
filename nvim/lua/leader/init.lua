local M = {}

local home = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h:h")

M.config = {
  wake = { home .. "/bin/leader", "up" },
  settle = { home .. "/bin/leader" },
  review = { home .. "/bin/leader", "review" },
  homes = vim.fn.expand("~/.jsmhq"),
  tmux = { "tmux" },
  prefixes = { "leader", "hq" },
  interval = 2000,
  working_seconds = 10,
  board_width = 0.42,
  to_board = "<C-\\><C-l>",
  leave = "<Esc>",
  interrupt = "<leader><Esc>",
  close = "q",
  move = { h = "sh", j = "sj", k = "sk", l = "sl" },
  quiet = { "<S-h>", "<S-l>" },
  scroll = { up = "<C-u>", down = "<C-d>", top = "gg", bottom = "G", lines = true },
  wheel = true,
  agent_size = 0.9,
  models = { "opus", "fable", "sonnet", "haiku" },
  efforts = { "low", "medium", "high", "xhigh", "max" },
  enter_ms = 400,
  answer_ms = 1500,
}

---Changes the defaults: the tmux command, the session prefixes, the refresh interval,
---the keys, `wake`: the command that starts the team, or false to start nobody, `settle`:
---the command that answers what an agent asked of you, and `homes`: the folder that holds
---what the engine keeps for each project. `review` is the command behind "Review a pull
---request" on the board, run in the project's folder; false takes the line away. `models` and `efforts` are what `m` and `e` offer
---on the board; false takes the key away. `scroll` holds the keys that move through an
---agent's conversation, and `wheel` lets the mouse wheel do it while the cursor is in a
---terminal of the view.
---@param opts table?
function M.setup(opts)
  opts = opts or {}
  M.config = vim.tbl_extend("force", M.config, opts)
end

---Opens the team view of the project that holds `path`.
---Without a path: the project of the current file, or of the current folder.
---@param path string?
---@param standalone boolean? closing the view quits Neovim
---@return table? view
function M.open(path, standalone)
  local project = require("leader.project")
  local start = (path and path ~= "") and vim.fn.expand(path) or nil
  local root
  if start then
    root = project.find(start)
  else
    local file = vim.api.nvim_buf_get_name(0)
    start = vim.fn.getcwd()
    root = (file ~= "" and vim.bo.buftype == "" and project.find(vim.fs.dirname(file))) or project.find(start)
  end
  if not root then
    vim.notify(("leader: no .jsmhq/config.json found from %s upwards"):format(start), vim.log.levels.ERROR)
    return nil
  end
  return require("leader.view").open(root, M.config, standalone)
end

return M
