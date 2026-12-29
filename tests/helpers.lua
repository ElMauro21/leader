local M = {}

M.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
M.demo = M.root .. "/tests/fixtures/demo"

function M.eq(expected, actual, label)
  if not vim.deep_equal(expected, actual) then
    error(("%sexpected %s, got %s"):format(label and (label .. ": ") or "", vim.inspect(expected), vim.inspect(actual)), 2)
  end
end

function M.truthy(value, label)
  if not value then
    error(label or "expected a truthy value", 2)
  end
end

function M.line_with(lines, text)
  for number, line in ipairs(lines) do
    if line:find(text, 1, true) then
      return line, number
    end
  end
  error(("no line contains %q in:\n%s"):format(text, table.concat(lines, "\n")), 2)
end

function M.has(line, text)
  if not line:find(text, 1, true) then
    error(("%q does not contain %q"):format(line, text), 2)
  end
end

function M.lacks(line, text)
  if line:find(text, 1, true) then
    error(("%q should not contain %q"):format(line, text), 2)
  end
end

return M
