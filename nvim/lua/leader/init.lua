local M = {}

M.config = {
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
}

---Changes the defaults: the tmux command, the session prefixes, the refresh interval.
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
