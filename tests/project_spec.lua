local h = require("helpers")
local project = require("leader.project")

return {
  { "find walks up to the folder that holds .jsmhq/config.json", function()
    h.eq(h.demo, project.find(h.demo .. "/apps/web"))
    h.eq(h.demo, project.find(h.demo))
  end },

  { "find returns nil outside a project", function()
    h.eq(nil, project.find("/"))
  end },

  { "load reads the project, the team and the plan", function()
    local loaded = assert(project.load(h.demo))
    h.eq("demo", loaded.id)
    h.eq("example/demo", loaded.repo)
    h.eq({ "mauro", "nana", "camilin" }, vim.tbl_map(function(agent) return agent.id end, loaded.team))
    h.eq(true, loaded.team[1].lead)
    h.eq("sandbox", loaded.team[2].mode)
    h.eq(3, #loaded.boards)
    h.eq(6, #loaded.tasks)
  end },

  { "load turns JSON null into nil", function()
    local loaded = assert(project.load(h.demo))
    h.eq(nil, loaded.tasks[1].ownerId)
    h.eq(nil, loaded.tasks[1].prNumber)
    h.eq(11, loaded.tasks[2].prNumber)
  end },

  { "load works without a plan", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.jsmhq", "p")
    vim.fn.writefile(vim.fn.readfile(h.demo .. "/.jsmhq/config.json"), root .. "/.jsmhq/config.json")
    local loaded = assert(project.load(root))
    h.eq({}, loaded.boards)
    h.eq({}, loaded.tasks)
    vim.fn.delete(root, "rf")
  end },

  { "load explains a config it cannot read", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.jsmhq", "p")
    vim.fn.writefile({ "{ not json" }, root .. "/.jsmhq/config.json")
    local loaded, err = project.load(root)
    h.eq(nil, loaded)
    h.has(err, "config.json")
    vim.fn.delete(root, "rf")
  end },

  { "load keeps the last good plan while the file is half written", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.jsmhq", "p")
    vim.fn.writefile(vim.fn.readfile(h.demo .. "/.jsmhq/config.json"), root .. "/.jsmhq/config.json")
    vim.fn.writefile({ '{ "boards": [' }, root .. "/.jsmhq/plan.json")
    local previous = assert(project.load(h.demo))
    local loaded = assert(project.load(root, previous))
    h.eq(6, #loaded.tasks)
    h.truthy(loaded.plan_error, "the broken plan is reported")
    vim.fn.delete(root, "rf")
  end },

  { "stamp changes when the plan changes", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.jsmhq", "p")
    vim.fn.writefile(vim.fn.readfile(h.demo .. "/.jsmhq/config.json"), root .. "/.jsmhq/config.json")
    local before = project.stamp(root)
    vim.fn.writefile({ '{ "boards": [], "tasks": [] }' }, root .. "/.jsmhq/plan.json")
    h.truthy(before ~= project.stamp(root), "the stamp must differ")
    vim.fn.delete(root, "rf")
  end },
  { "needs lists what is open for me, who waits first, and who asks in its terminal", function()
    local home = vim.fn.tempname()
    vim.fn.mkdir(home, "p")
    vim.fn.writefile({ vim.json.encode({
      { id = "ai3", fromId = "camilin", taskId = vim.NIL, title = "Pick the palette", details = "One of two.", waiting = false, status = "open", at = "2026-01-03T10:00:00.000Z" },
      { id = "ai2", fromId = "nana", taskId = "DMO-T02", title = "Put the test key", details = "In .env.", waiting = true, status = "open", at = "2026-01-02T10:00:00.000Z" },
      { id = "ai1", fromId = "nana", taskId = vim.NIL, title = "Old one", details = "Done.", waiting = true, status = "done", at = "2026-01-01T10:00:00.000Z" },
    }) }, home .. "/action-items.json")
    vim.fn.writefile({ vim.json.encode({
      nana = { turn = "asking", at = "2026-01-03T10:00:00.000Z", note = "Claude needs your permission to use Bash" },
      camilin = { turn = "open", at = "2026-01-03T10:00:00.000Z" },
    }) }, home .. "/leader-turns.json")
    local needs = project.needs(home)
    h.eq({ "ai2", "ai3" }, vim.tbl_map(function(ask) return ask.id end, needs.asks))
    h.eq({ id = "ai2", from = "nana", task = "DMO-T02", title = "Put the test key", details = "In .env.", waiting = true }, needs.asks[1])
    h.eq(nil, needs.asks[2].task)
    h.eq({ nana = "Claude needs your permission to use Bash" }, needs.asking)
    vim.fn.delete(home, "rf")
  end },

  { "needs is empty without files, or with files that can't be read", function()
    local home = vim.fn.tempname()
    h.eq({ asks = {}, asking = {}, reviews = {} }, project.needs(home))
    vim.fn.mkdir(home, "p")
    vim.fn.writefile({ "{ not json" }, home .. "/action-items.json")
    vim.fn.writefile({ '["a list"]' }, home .. "/leader-turns.json")
    vim.fn.writefile({ '{ "reviews": "none" }' }, home .. "/leader-reviews.json")
    h.eq({ asks = {}, asking = {}, reviews = {} }, project.needs(home))
    vim.fn.delete(home, "rf")
  end },

  { "needs reads Claude's usage from what its status line was told", function()
    local home = vim.fn.tempname()
    vim.fn.mkdir(home, "p")
    vim.fn.writefile({ vim.json.encode({ model = { id = "x" }, rate_limits = {
      five_hour = { used_percentage = 15, resets_at = 1798740600 },
      seven_day = { used_percentage = 6.5, resets_at = 1799161200 },
    } }) }, home .. "/leader-usage.json")
    h.eq({ session = { used = 15, resets_at = 1798740600 }, week = { used = 6.5, resets_at = 1799161200 } }, project.needs(home).usage)
    vim.fn.writefile({ vim.json.encode({ model = { id = "x" } }) }, home .. "/leader-usage.json")
    h.eq(nil, project.needs(home).usage)
    vim.fn.delete(home, "rf")
  end },

  { "needs reads the order of the reviews the engine keeps", function()
    local home = vim.fn.tempname()
    vim.fn.mkdir(home, "p")
    vim.fn.writefile({ vim.json.encode({
      at = 1700000000,
      reviews = {
        { number = 93, title = "[GEM-T11] feat(ui): ask Grit", taskId = "GEM-T11", branch = "feat/camilin-a", state = "ready", after = {} },
        { number = 94, title = "feat(ui): no task", taskId = vim.NIL, branch = "feat/camilin-b", state = "wait", after = { { number = 93, why = "shares 2 files" } } },
        "not a review",
      },
    }) }, home .. "/leader-reviews.json")
    local needs = project.needs(home)
    h.eq(1700000000, needs.reviews_at)
    h.eq({
      { number = 93, title = "[GEM-T11] feat(ui): ask Grit", task = "GEM-T11", state = "ready", after = {} },
      { number = 94, title = "feat(ui): no task", state = "wait", after = { { number = 93, why = "shares 2 files" } } },
    }, needs.reviews)
    vim.fn.delete(home, "rf")
  end },
}
