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
}
