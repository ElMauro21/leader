local h = require("helpers")
local tmux = require("leader.tmux")

local CONFIG = { tmux = { "tmux" }, prefixes = { "leader", "hq" } }

local RULE = string.rep("─", 60)

local function screen(typed, footer)
  return table.concat({
    "⏺ ok",
    "",
    RULE,
    "❯ " .. typed,
    RULE,
    footer or "  ⏵⏵ auto mode on (shift+tab to cycle)",
    "",
  }, "\n")
end

local READY = screen("")

local MENU = table.concat({
  "  ⎿  Cancelled",
  string.rep("▔", 60),
  "  Select model",
  "    1.  Default (recommended)  Opus 5.6 · For complex work and everyday tasks",
  "  ❯ 2.  Opus 5.6 ✔             For complex work and everyday tasks",
  "    4.  Sonnet 5.6             Most efficient for simpler tasks",
  "  ● High effort ←/→ to adjust",
  "  ↑/↓ to navigate · s to use this session only · enter to save · esc to cancel",
  "",
}, "\n")

return {
  { "windows are read as the age of each session", function()
    local sessions = tmux.parse("hq-demo-nana\t995\nhq-demo-mauro\t400\n", 1000)
    h.eq({ ["hq-demo-nana"] = { age = 5 }, ["hq-demo-mauro"] = { age = 600 } }, sessions)
  end },

  { "a session with several windows keeps the most recent one", function()
    h.eq({ s = { age = 1 } }, tmux.parse("s\t900\ns\t999\ns\t10\n", 1000))
  end },

  { "a session whose program ended is told from one that runs", function()
    local sessions = tmux.parse("hq-demo-mauro\t990\t1\nhq-demo-nana\t995\t0\n", 1000)
    h.eq({ ["hq-demo-mauro"] = { age = 10, ended = true }, ["hq-demo-nana"] = { age = 5 } }, sessions)
    local agents = tmux.agents(CONFIG, "demo", { { id = "mauro" }, { id = "nana" } }, sessions)
    h.eq(true, agents.mauro.ended)
    h.eq(nil, agents.nana.ended)
  end },

  { "lines that are not sessions are ignored", function()
    h.eq({}, tmux.parse("no server running on /tmp/tmux\n", 1000))
    h.eq({}, tmux.parse("", 1000))
  end },

  { "an agent is found under the first prefix that has a session", function()
    local running = { ["hq-demo-nana"] = { age = 3 } }
    h.eq("hq-demo-nana", tmux.session(CONFIG, "demo", "nana", running))
    h.eq("leader-demo-mauro", tmux.session(CONFIG, "demo", "mauro", running))
  end },

  { "agents are keyed by id with the age of their session", function()
    local running = { ["hq-demo-nana"] = { age = 3 }, ["hq-other-nana"] = { age = 1 } }
    local team = { { id = "mauro" }, { id = "nana" } }
    h.eq({ nana = { age = 3, name = "hq-demo-nana" } }, tmux.agents(CONFIG, "demo", team, running))
  end },

  { "a session is attached at the size of its terminal, never read-only", function()
    local argv = tmux.attach(CONFIG, "hq-demo-nana")
    h.eq({ "env", "-u", "TMUX", "tmux", "attach-session", "-t", "=hq-demo-nana" }, argv)
    h.lacks(table.concat(argv, " "), "ignore-size")
    h.lacks(table.concat(argv, " "), "read-only")
  end },

  { "the shells Claude Code keeps running are read under its prompt", function()
    h.eq(0, tmux.shells(READY))
    h.eq(1, tmux.shells(screen("", "  ⏵⏵ auto mode on · 1 shell · ↓ to manage")))
    h.eq(2, tmux.shells(screen("", "  ⏵⏵ auto mode on · 2 shells · esc to interrupt · ↓ to manage")))
    h.eq(12, tmux.shells(screen("", "  ⏵⏵ accept edits on · 12 shells")))
  end },

  { "shells named in the conversation are not counted", function()
    h.eq(0, tmux.shells("✻ Sautéed for 22s · 2 shells still running\n" .. READY))
    h.eq(0, tmux.shells("I started 3 shells for you\n"))
    h.eq(0, tmux.shells(""))
  end },

  { "an empty prompt is told from a half-written one", function()
    h.eq("", tmux.prompt(READY))
    h.eq("", tmux.prompt(screen('Try "how do I log an error?"')))
    h.eq("", tmux.prompt(screen("\194\160")))
    h.eq("hola mauro", tmux.prompt(screen("hola mauro")))
  end },

  { "a menu or a question in place of the prompt is not a prompt", function()
    h.eq(nil, tmux.prompt(MENU))
    h.eq(nil, tmux.prompt("tick\ntick\n"))
    h.eq(nil, tmux.prompt(""))
    h.eq(nil, tmux.prompt(RULE .. "\n❯ a first line\n  and a second one\n" .. RULE .. "\n  ⏵⏵ auto mode on\n"))
  end },

  { "the model and the effort an agent answers with are read from its screen", function()
    local said = "❯ /model sonnet\n  ⎿  Set model to Sonnet 5.6 and saved as your default for new sessions\n"
      .. "❯ /effort high\n  ⎿  Set effort level to high (saved as your default for new sessions): Comprehensive\n"
    h.eq("Sonnet 5.6", tmux.answer(said .. READY, "model"))
    h.eq("high", tmux.answer(said .. READY, "effort"))
    h.eq(nil, tmux.answer(READY, "model"))
    h.eq(nil, tmux.answer(MENU, "effort"))
  end },

  { "the latest answer wins", function()
    local said = "  ⎿  Set model to Sonnet 5.6 and saved as your default\n  ⎿  Set model to Opus 5.6 and saved as your default\n"
    h.eq("Opus 5.6", tmux.answer(said, "model"))
  end },

  { "text is written at exactly one session's prompt, as given", function()
    h.eq(
      { "tmux", "send-keys", "-t", "=hq-demo-nana:", "-l", "--", "/effort high" },
      tmux.write_command(CONFIG, "hq-demo-nana", "/effort high")
    )
  end },

  { "a key is sent to exactly one session", function()
    h.eq({ "tmux", "send-keys", "-t", "=hq-demo-mauro:", "Escape" }, tmux.send_command(CONFIG, "hq-demo-mauro", "Escape"))
  end },

  { "a private tmux server is used when configured", function()
    local config = { tmux = { "tmux", "-L", "x" }, prefixes = { "hq" } }
    h.eq({ "env", "-u", "TMUX", "tmux", "-L", "x", "attach-session", "-t", "=s" }, tmux.attach(config, "s"))
  end },
}
