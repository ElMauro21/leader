local h = require("helpers")
local tmux = require("leader.tmux")

local CONFIG = { tmux = { "tmux" }, prefixes = { "leader", "hq" } }

return {
  { "windows are read as the age of each session", function()
    local sessions = tmux.parse("hq-demo-nana\t995\nhq-demo-mauro\t400\n", 1000)
    h.eq({ ["hq-demo-nana"] = { age = 5 }, ["hq-demo-mauro"] = { age = 600 } }, sessions)
  end },

  { "a session with several windows keeps the most recent one", function()
    h.eq({ s = { age = 1 } }, tmux.parse("s\t900\ns\t999\ns\t10\n", 1000))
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

  { "the lead is attached to type, an agent only to watch", function()
    h.eq({ "env", "-u", "TMUX", "tmux", "attach-session", "-t", "=hq-demo-mauro" }, tmux.attach(CONFIG, "hq-demo-mauro", false))
    h.eq(
      { "env", "-u", "TMUX", "tmux", "attach-session", "-f", "ignore-size", "-t", "=hq-demo-nana" },
      tmux.attach(CONFIG, "hq-demo-nana", true)
    )
  end },

  { "a key is sent to exactly one session", function()
    h.eq({ "tmux", "send-keys", "-t", "=hq-demo-mauro:", "Escape" }, tmux.send_command(CONFIG, "hq-demo-mauro", "Escape"))
  end },

  { "a private tmux server is used when configured", function()
    local config = { tmux = { "tmux", "-L", "x" }, prefixes = { "hq" } }
    h.eq({ "env", "-u", "TMUX", "tmux", "-L", "x", "attach-session", "-t", "=s" }, tmux.attach(config, "s", false))
  end },
}
