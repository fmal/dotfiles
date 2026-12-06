-- List the agents in your Rex session, each with the command that messages it.
--
--   rex do <skill>/scripts/team.lua [host=HOST]
--
-- With host=, a label from `rex hosts` or a Rex host ID, it lists every
-- session on that host. Each line is `agent: NAME; message it with: COMMAND`.
-- Tabs and panes prefixed with a possibly indented ↳ are subagents. Teammates are the other
-- labeled tabs and panes. An agent whose CLI reports its status (OSC 7501) shows it: working, idle or
-- blocked. An agent in a linked worktree on this host also shows its branch and worktree.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*[/\\])")
local lib = dofile(dir .. "lib.lua")

local a = lib.args("team.lua [host=HOST]")
local host = lib.host(a.host and tostring(a.host))
local mine, me = lib.me()

-- What BLOCK's program last reported: blocked if any of its records is,
-- else working if any is, else idle. Nil if it reported nothing, or if
-- BLOCK isn't a terminal.
local api = host and assert(rex.server(host)) or rex
local function status(session, block)
  local r = api.call("block.method", { session_id = session, block_id = block, method = "program_status", args = {} })
  if not r or #r.records == 0 then return end
  local states = {}
  for _, record in ipairs(r.records) do states[record.state] = true end
  return states.blocked and "blocked" or states.working and "working" or "idle"
end

local sessions = { { session_id = mine } }
if host then sessions = lib.call("session.list", {}, host).sessions end
for _, s in ipairs(sessions) do
  if host then print("session: " .. (s.label or s.session_id)) end
  for _, b in ipairs(lib.blocks(s.session_id, host)) do
    print(not host and b.id == me and "you: " .. b.name or "agent: " .. b.name .. "; message it with: " .. lib.send_command(b.id, "<message>", host))
    local state = status(s.session_id, b.id)
    if state then print("  status: " .. state) end
    -- Git runs here, so only this host's checkouts can be read.
    local process = not host and rex.call("block.method", { session_id = s.session_id, block_id = b.id, method = "process", args = {} })
    local cwd = process and process.foreground and process.foreground.cwd
    local worktree = cwd and lib.worktree(cwd)
    if worktree then
      print("  branch: " .. worktree.branch)
      print("  worktree: " .. worktree.path)
    end
  end
end
