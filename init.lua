rex.bind("cmd+k", "com.superlogical.terminal.clear")
rex.bind("cmd+j>cmd+k", "session.switch")

local PROTECTED_FOLDERS = os.getenv("HOME") .. "/.config/rex/protected-folders"

local function isInside(path, root)
  return path == root or path:sub(1, #root + 1) == root .. "/"
end

local function protectedRoot(path)
  local file = io.open(PROTECTED_FOLDERS)
  if not file then return nil end
  local found
  for line in file:lines() do
    local root = line:match("^%s*(.-)[%s/]*$"):gsub("^~", os.getenv("HOME"))
    if root ~= "" and isInside(path, root) then found = root end
  end
  file:close()
  return found
end

local AGENT_FILE = os.getenv("HOME") .. "/.config/rex/agent"

local function agent()
  local file = io.open(AGENT_FILE)
  local name = file and file:read("l")
  if file then file:close() end
  name = name and name:match("^%s*(%S+)%s*$")
  if not name then error("Write the command of your agent into " .. AGENT_FILE, 0) end
  return name
end

local SHELL = "com.superlogical.terminal.shell"

local function agentFolder(ctx)
  local process, err = rex.block.call(
    "com.superlogical.terminal", "process", { block_id = ctx.block_id })
  if err ~= nil then error(err, 0) end

  local cwd = process.foreground and process.foreground.cwd
  if not cwd then error("Can't tell which folder this pane is in.", 0) end
  local root = protectedRoot(cwd)
  if root then
    error(root .. " is listed in " .. PROTECTED_FOLDERS .. ", so no agent starts there.", 0)
  end
  return cwd
end

local function openPair(label, cwd, left, right)
  local window, err = rex.session.new_window{
    window_label = label,
    focus = true,
    layout = rex.layout.horizontal(0.6,
      rex.layout.block{ flavor = SHELL, options = { command = left, cwd = cwd } },
      rex.layout.block{ flavor = SHELL, options = { command = right, cwd = cwd } }),
  }
  if err ~= nil then error(err, 0) end
  return { window_id = window.window_id, block_ids = window.block_ids }
end

rex.action{
  name = "work",
  title = "Open Work Tab (Agent + Shell)",
  description = "Open a tab in this pane's folder with your agent on the left and a shell on the right.",
  run = function(ctx)
    local cwd = agentFolder(ctx)
    return openPair(cwd:match("([^/]+)$"), cwd, { agent() }, nil)
  end,
}

rex.action{
  name = "jarvis",
  title = "Open Jarvis (Status Screen + Agent)",
  description = "Open a tab with the live status screen, which also speaks, and your agent beside it.",
  run = function(ctx)
    local screen = os.getenv("HOME") .. "/.config/rex/bin/jarvis"
    return openPair("JARVIS", agentFolder(ctx), { screen }, { agent() })
  end,
}
rex.bind("cmd+j>cmd+j", "jarvis")

rex.action{
  name = "briefing",
  title = "Jarvis Briefing",
  description = "Open a tab that reads today's calendar and Jira work aloud.",
  run = function()
    local window, err = rex.session.new_window{
      window_label = "BRIEFING",
      focus = true,
      layout = rex.layout.block{ flavor = SHELL, options = {
        cwd = os.getenv("HOME"),
        command = { "sh", "-c", '"$HOME/.config/rex/bin/briefing"; exec zsh -l' },
      } },
    }
    if err ~= nil then error(err, 0) end
    return { window_id = window.window_id, block_ids = window.block_ids }
  end,
}
rex.bind("cmd+j>cmd+b", "briefing")
