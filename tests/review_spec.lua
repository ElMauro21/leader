local h = require("helpers")

local ROOT = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

---Runs `leader review` in a fresh repository, with stand-ins for gh and review-pr on the
---PATH, and returns what it printed, how it ended and what review-pr was called with.
local function review(typed, args, without)
  local dir = vim.fn.tempname()
  local bin, repo = dir .. "/bin", dir .. "/repo"
  vim.fn.mkdir(bin, "p")
  vim.fn.mkdir(repo .. "/sub", "p")
  local function tool(name, body)
    vim.fn.writefile(vim.list_extend({ "#!/bin/sh" }, body), bin .. "/" .. name)
    vim.fn.setfperm(bin .. "/" .. name, "rwxr-xr-x")
  end
  tool("gh", { 'echo "12  feat: one  feat/nana-one"' })
  if not without then
    tool("review-pr", { 'echo "$1 in $(pwd -P)" >> "' .. dir .. '/calls"', '[ "$1" = 13 ] && exit 3', "exit 0" })
  end
  vim.system({ "git", "init", "-q", repo }):wait()
  local argv = vim.list_extend({ ROOT .. "/bin/leader", "review" }, args or {})
  local out = vim.system(argv, { cwd = repo .. "/sub", stdin = typed, text = true, env = { PATH = bin .. ":/usr/bin:/bin" } }):wait()
  local calls = vim.fn.filereadable(dir .. "/calls") == 1 and vim.fn.readfile(dir .. "/calls") or {}
  local real = vim.uv.fs_realpath(repo)
  vim.fn.delete(dir, "rf")
  return out, calls, real
end

return {
  { "it lists the open pull requests, asks for a number and hands it to review-pr at the top of the repository", function()
    local out, calls, repo = review("#12\n\n")
    h.eq(0, out.code)
    h.has(out.stdout, "Open pull requests of repo:")
    h.has(out.stdout, "12  feat: one")
    h.has(out.stdout, "Pull request to review (Enter leaves): ")
    h.eq({ "12 in " .. repo }, calls)
  end },

  { "after a review it asks again, and Enter alone leaves", function()
    local out, calls = review("12\n14\n\n")
    h.eq(0, out.code)
    h.eq(2, #calls)
    h.eq(3, select(2, out.stdout:gsub("Pull request to review", "")))
  end },

  { "what is not a number never reaches review-pr", function()
    local out, calls = review("12; rm -rf x\n--list\n\n")
    h.eq(0, out.code)
    h.eq({}, calls)
    h.has(out.stdout, "Not a pull request number: 12; rm -rf x")
  end },

  { "a review-pr that fails is said so, and the next one can be picked", function()
    local out, calls = review("13\n12\n\n")
    h.eq(0, out.code)
    h.has(out.stdout, "review-pr ended with 3.")
    h.eq(2, #calls)
  end },

  { "a number given up front is reviewed without asking first", function()
    local out, calls, repo = review("\n", { ".", "15" })
    h.eq({ "15 in " .. repo }, calls)
    h.eq(1, select(2, out.stdout:gsub("Pull request to review", "")))
  end },

  { "without review-pr on the PATH it says how to fix it and fails", function()
    local out, calls = review("12\n", nil, true)
    h.eq(1, out.code)
    h.has(out.stdout, "review-pr is not on your PATH")
    h.eq({}, calls)
  end },
}
