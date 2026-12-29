local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root .. "/nvim")
package.path = root .. "/tests/?.lua;" .. package.path
vim.o.swapfile = false

local only = _G.arg and _G.arg[1]
local passed, failed = 0, {}

for _, file in ipairs(vim.fn.sort(vim.fn.glob(root .. "/tests/*_spec.lua", false, true))) do
  local spec = vim.fn.fnamemodify(file, ":t:r")
  if not only or spec:find(only, 1, true) then
    for _, case in ipairs(dofile(file)) do
      local ok, err = xpcall(case[2], debug.traceback)
      if ok then
        passed = passed + 1
      else
        table.insert(failed, ("%s: %s\n%s"):format(spec, case[1], err))
      end
    end
  end
end

for _, message in ipairs(failed) do
  io.stdout:write("FAIL  " .. message .. "\n\n")
end
io.stdout:write(("%d passed, %d failed\n"):format(passed, #failed))
os.exit(#failed == 0 and 0 or 1)
