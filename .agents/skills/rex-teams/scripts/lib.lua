-- Shared by the scripts. Rex runs them with `rex do`,
-- so they need nothing but rex.
local lib = {}

-- Refuse with WHY, a plain sentence, unless OK. Rex prints an assert's
-- file and line; error(why, 0) prints just why.
function lib.need(ok, why)
  if not ok then error(why, 0) end
  return ok
end

-- The script's arguments. USAGE is its one usage line, as
-- "send.lua [host=HOST] block=BLOCK ..."; the keys in it are the ones the
-- script takes. Any other key is refused, so a misspelt or unsupported one
-- isn't quietly ignored.
function lib.args(usage)
  lib.usage = "usage: rex do <skill>/scripts/" .. usage
  for key in pairs(rex.args) do
    -- Rex's Lua has no %f, so the key follows a non-word character.
    lib.need((" " .. usage):find("[^%w]" .. tostring(key):gsub("%p", "%%%0") .. "="), "unknown argument " .. tostring(key) .. "=. " .. lib.usage)
  end
  return rex.args
end

lib.windows = package.config:sub(1, 1) == "\\"
lib.sep = lib.windows and "\\" or "/"
lib.dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*[/\\])")

-- Everything rex-teams keeps lives in one fixed folder (decision 012):
-- ~/.local/state/rex-teams, and %LOCALAPPDATA%\rex-teams on Windows. It
-- ignores $XDG_STATE_HOME: a postman Rex starts never sees the shell's
-- variables, so a root read from one would strand every message. An empty
-- variable counts as unset.
local function env(name)
  local value = os.getenv(name)
  return value ~= "" and value or nil
end
local function unset(name) return name .. " isn't set, so rex-teams has no folder for its files" end
if lib.windows then
  lib.root = lib.need(env("LOCALAPPDATA"), unset("LOCALAPPDATA")) .. "\\rex-teams"
else
  lib.root = lib.need(env("HOME"), unset("HOME")) .. "/.local/state/rex-teams"
end

function lib.path(...)
  return table.concat({ lib.root, ... }, lib.sep)
end

-- Lua can't make folders, so ask the OS.
function lib.mkdir(path)
  local argv = lib.windows and { "cmd", "/c", "if", "not", "exist", path, "mkdir", path } or { "mkdir", "-p", path }
  assert(assert(rex.exec(argv)).ok, "can't make " .. path)
end

function lib.write(path, text)
  local f = assert(io.open(path, "w"))
  assert(f:write(text))
  assert(f:close())
end

-- Rex on HOST, a label from `rex hosts`, or on this host when HOST is nil.
-- rex.server fails on a label it doesn't know, so nothing lands on this host instead.
function lib.call(method, args, host)
  return assert((host and assert(rex.server(host)) or rex).call(method, args))
end

-- This host's Rex host ID.
function lib.host_id()
  return assert(lib.call("server.status", {}).host_id, "Rex didn't report this host's host_id")
end

-- The `rex hosts` label of HOST, a label or a host ID, or nil for this
-- host: no HOST, or this host's own ID (decision 014 item 7).
function lib.host(host)
  if not host or not host:match("^%x+%-%x+%-%x+%-%x+%-%x+$") then return host end
  if host == lib.host_id() then return end
  -- rex.server reads the hosts `rex hosts` lists, so look the ID up there.
  local r = assert(rex.exec({ "rex", "hosts", "--json" }, { timeout = 10 }))
  lib.need(r.ok, "rex hosts failed: " .. tostring(r.stderr))
  for _, h in ipairs(rex.json.decode(r.stdout).hosts or {}) do
    if h.host.host_id == host then return h.host.label end
  end
  error("this Rex has no host with ID " .. host .. ". Add it with rex hosts add, then try again", 0)
end

-- The tabs of SESSION on HOST, attached, in order, each with its panes'
-- blocks and its layers, as session.view gives them. Rex leaves windows out
-- of a session with none, such as the postman's.
function lib.tabs(session, host)
  lib.attach(session, host)
  local tabs = {}
  for _, window in ipairs(lib.call("session.view", { session_id = session }, host).windows or {}) do
    local blocks = {}
    for _, layer in ipairs(window.layers) do
      for _, block in ipairs(layer.blocks) do blocks[#blocks + 1] = block end
    end
    tabs[#tabs + 1] = { id = window.window_id, label = window.label, blocks = blocks, layers = window.layers }
  end
  return tabs
end

-- The session, attached, and full ID of the block NAME names on HOST
-- (decision 014 item 6): a block ID, its last 6+ characters, or a name as
-- team.lua shows it: a block's label, or a tab's label for its one pane or,
-- in a split tab, for the one pane that goes by the tab's name. Like
-- team.lua, it looks first where team.lua looks for CALLER, a full block ID:
-- in the caller's session with no HOST, or in every session on HOST. Only
-- then does it look in this host's other sessions. An ambiguous name lists
-- the choices; a split tab's label is refused if no pane, or several, go by it.
function lib.target(host, name, caller)
  local r = lib.call("target.resolve", { queries = { name }, kinds = { "block", "window" } }, host).results[1]
  local seen, found = {}, {}
  for _, c in ipairs(r.status == "resolved" and { r.target } or r.candidates or {}) do
    local block, split = c.block_id, nil
    if c.kind == "window" then
      for _, tab in ipairs(lib.tabs(c.session_id, host)) do
        if tab.id == c.window_id then
          local named = {}
          for _, b in ipairs(tab.blocks) do
            if #tab.blocks == 1 or lib.label(tab, b) == tab.label then named[#named + 1] = b.block_id end
          end
          if #named == 1 then block = named[1] else split = #tab.blocks end
        end
      end
    end
    -- A one-pane tab and its pane are one choice.
    if not seen[block or c.window_id] then
      seen[block or c.window_id] = true
      found[#found + 1] = { session = c.session_id, block = block, split = split,
        text = (block or "the tab") .. " (" .. tostring(c.label) .. ", " .. tostring(c.where) .. ")" }
    end
  end
  local near, choices, last = {}, {}, nil
  local mine = #found > 1 and not host and caller and lib.target(nil, caller)
  for _, f in ipairs(found) do
    if f.session == mine then near[#near + 1] = f end
  end
  for _, f in ipairs(#near > 0 and near or found) do
    last = f
    choices[#choices + 1] = f.text
  end
  if #choices == 1 and last.block then
    lib.attach(last.session, host)
    return last.session, last.block
  end
  lib.need(#choices ~= 1, "block " .. name .. " is a tab with " .. tostring(last and last.split) .. " panes; name one of its panes. See their names with team.lua")
  lib.need(#choices > 0, "block " .. name .. " not found. See the names with team.lua")
  error("block " .. name .. " could be " .. table.concat(choices, ", "), 0)
end

-- Git runs on the machine running this script, like the task files.
function lib.worktree(cwd)
  local opts = { timeout = 2, env = { GIT_DIR = false, GIT_WORK_TREE = false, GIT_COMMON_DIR = false } }
  local r = rex.exec({ "git", "-C", cwd, "rev-parse", "--absolute-git-dir", "--path-format=absolute", "--git-common-dir", "--show-toplevel" }, opts)
  if not r or not r.ok then return end
  local gitdir, common, root = r.stdout:gsub("\r\n", "\n"):match("^([^\n]+)\n([^\n]+)\n([^\n]+)\n$")
  if not root or gitdir == common then return end
  local branch = rex.exec({ "git", "-C", cwd, "symbolic-ref", "--quiet", "--short", "HEAD" }, opts)
  return {
    path = root,
    branch = branch and branch.ok and branch.stdout:gsub("[\r\n]+$", "")
      or (branch and branch.code == 1 and "detached HEAD" or "unknown"),
  }
end

-- The block of the agent running this script, as Rex set it in REX_BLOCK
-- in its terminal.
function lib.block()
  return lib.need(env("REX_BLOCK"), "run this inside a Rex terminal")
end

-- The agent running this script: its session, attached, and full block ID. A pane
-- keeps its ID when its tab moves to another session, so look its session
-- up instead of trusting an environment variable.
function lib.me()
  return lib.target(nil, lib.block())
end

-- A script must attach to a session before it can act on it.
function lib.attach(session, host)
  lib.call("session.attach", { session_id = session }, host)
end

-- The name of BLOCK in TAB: its own label, wherever it lives, so a pane
-- pulled out into a tab or a tab moved into a split keeps its name
-- (decision 015). Rex labels an unnamed pane "shell"; that one goes by its
-- tab's label.
function lib.label(tab, block)
  return block.label ~= "shell" and block.label or tab.label or ""
end

-- Every block in a session, with its name.
function lib.blocks(session, host)
  local out = {}
  for _, tab in ipairs(lib.tabs(session, host)) do
    for _, block in ipairs(tab.blocks) do
      out[#out + 1] = { id = block.block_id, name = lib.label(tab, block) }
    end
  end
  return out
end

-- The name of BLOCK in SESSION on HOST, or its ID if it isn't there.
function lib.name(session, block, host)
  for _, b in ipairs(lib.blocks(session, host)) do
    if b.id == block then return b.name end
  end
  return block
end

-- The absolute paths of PATHS, read the way a program in BLOCK's terminal
-- would, so relative paths and ~ work. Each must exist. BLOCK is the
-- sender's, on this host, so Lua can open the path.
function lib.locate(session, block, paths)
  local found = {}
  for _, path in ipairs(paths) do
    local dir = lib.call("block.method", { session_id = session, block_id = block, method = "list_dir", args = { path = path, limit = 1 } })
    -- not_dir is a file, or a path through one, such as a.md/x, which
    -- won't open.
    if dir.status == "not_dir" then
      local file = io.open(dir.path)
      if not file then error("file " .. path .. " doesn't exist", 0) end
      file:close()
    elseif dir.status ~= "ok" then
      error("file " .. path .. ": " .. dir.status, 0)
    end
    -- The message is one line.
    lib.need(not dir.path:find("[\r\n]"), "file " .. path .. ": a path with a line break can't go in a message")
    found[#found + 1] = dir.path
  end
  return found
end

-- The root of BLOCK, in SESSION on HOST, as an absolute path there: this
-- host's lib.root, or on another host the default root, with ~ read the
-- way BLOCK's terminal reads it. SESSION must be attached.
function lib.root_on(host, session, block)
  if not host then return lib.root end
  return lib.call("block.method", { session_id = session, block_id = block, method = "list_dir",
    args = { path = "~/.local/state/rex-teams", limit = 1 } }, host).path
end

-- Single quotes keep every character literal in POSIX shells.
function lib.quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- The command that sends a message to a terminal, for pasting into prompts.
-- Paths under home use ~ so they work on hosts with the same installation.
local home = env("HOME")
function lib.send_command(block, message, host)
  local path = lib.dir .. "send.lua"
  if home and path:sub(1, #home + 1) == home .. "/" then
    path = "~/" .. lib.quote(path:sub(#home + 2))
  else
    path = lib.quote(path)
  end
  return "rex do " .. path .. (host and " host=" .. lib.quote(host) or "")
    .. " block=" .. lib.quote(block) .. " message=" .. lib.quote(message)
end

-- A name for a message: the time and eight random letters. The sender
-- makes it, so a retry carries the same name and the postman can tell the
-- retry from a new message (decision 014).
local seeded
function lib.id()
  local f, bytes = io.open("/dev/urandom", "rb"), nil
  if f then
    bytes = f:read(8)
    f:close()
  end
  if not seeded then math.randomseed(os.time() + os.clock() * 1e6) seeded = true end
  local id = tostring(os.time()) .. "-"
  for i = 1, 8 do
    local n = bytes and bytes:byte(i) or math.random(0, 255)
    id = id .. string.char(97 + n % 26)
  end
  return id
end

-- The time SECONDS from now, as an alarm's due time. os.time() rounds the
-- true time down by up to 1 s, so it counts from the next whole second:
-- never early, and this adds up to 1 s of lateness.
function lib.from_now(seconds)
  return os.time() + 1 + seconds
end

return lib
