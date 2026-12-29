if vim.g.loaded_leader then
  return
end
vim.g.loaded_leader = true

vim.api.nvim_create_user_command("Leader", function(command)
  require("leader").open(command.args, vim.g.leader_standalone == 1)
end, { nargs = "?", complete = "dir", desc = "Open the team view of a project" })
