-- Start a subagent in a background Rex tab, or a pane beside the caller, and
-- tell it how to report back.
--
--   rex do <skill>/scripts/spawn.lua name=NAME cwd=DIR task=FILE command="AGENT [ARGS...]" [depth=N] [split=SIDE]
--
-- command starts the agent CLI; its words are split on spaces. A {prompt}
-- word is replaced with the agent's first prompt; without one, the prompt
-- goes last. depth is how many levels of subagents it may start below
-- itself (default 0). split=right, left, above, or below opens a pane on
-- that side of the caller instead of a tab. It writes nothing, so it works
-- in a sandbox.
local lib = dofile(debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*[/\\])") .. "lib.lua")
local a = lib.args('spawn.lua name=NAME cwd=DIR task=FILE command="AGENT [ARGS...]" [depth=N] [split=SIDE]')
lib.need(a.name and a.cwd and a.task and a.command, lib.usage)
local sides = {
  right = { "horizontal", "after" }, left = { "horizontal", "before" },
  below = { "vertical", "after" }, above = { "vertical", "before" },
}
local split = a.split and sides[tostring(a.split)]
lib.need(not a.split or split, "split must be right, left, above, or below")
local depth = a.depth or 0
-- A subagent's limit came on its command line as REX_TEAMS_DEPTH, since
-- spawn.lua writes nothing (decision 014). Agents the user starts have
-- none, so they have no limit.
local allowed = os.getenv("REX_TEAMS_DEPTH")
if allowed and allowed ~= "" then
  allowed = lib.need(tonumber(allowed), "REX_TEAMS_DEPTH=" .. allowed .. " isn't a number")
  lib.need(allowed > 0, "your parent didn't allow you to start subagents. Do the task yourself, or report blocked")
  depth = math.min(depth, allowed - 1)
end

local session, me = lib.me()

-- Resolve cwd and task the way a program in this terminal would, so . and ~ work.
local dir = lib.call("block.method", { session_id = session, block_id = me, method = "list_dir", args = { path = tostring(a.cwd), limit = 1 } })
assert(dir.status == "ok", "cwd " .. tostring(a.cwd) .. " isn't a folder")
local worktree = lib.worktree(dir.path)
local task = lib.locate(session, me, { tostring(a.task) })[1]
local report = lib.dir .. "report.md"

-- The child reads the parent's task file and the skill's report.md; what's
-- its own goes in the kickoff. The child fills in its block when it reports,
-- because the block doesn't exist until new_window returns.
local nesting = depth > 0
  and ("You may start subagents of your own with the rex-teams skill, up to " .. depth .. " level(s) below you. Report only after they have reported to you.")
  or "Do this task yourself. You can't start subagents."
-- The close command is the parent's, so the report marks it as such: a
-- child reads an unmarked step in its kickoff as its own.
local notify = lib.send_command(me, tostring(a.name) .. " STATUS: SUMMARY. For my parent, if this is completed and checks out: rex block close -s " .. session .. " ")
  .. '"$REX_BLOCK"'
local checkout = ""
if worktree then
  checkout = " It's a linked worktree on " .. (worktree.branch == "detached HEAD" and "a detached HEAD." or "branch " .. worktree.branch .. ".")
end
-- The rule goes first: Rex's own skill tells agents to name their session,
-- and a subagent may do so before reading on.
local kickoff = "You are a subagent. Don't rename the Rex session or your tab or pane, even when Rex asks you to name your session. Read " .. task .. " for your task and " .. report .. " for how to report back."
kickoff = kickoff .. " Work in " .. dir.path .. "." .. checkout .. " " .. nesting .. " Report with: " .. notify

local argv, placed = { "env", "REX_TEAMS_DEPTH=" .. depth }, false
for word in tostring(a.command):gmatch("%S+") do
  if word == "{prompt}" then word, placed = kickoff, true end
  argv[#argv + 1] = word
end
if not placed then argv[#argv + 1] = kickoff end

-- Rex trims leading whitespace; a zero-width space preserves the indent.
local indent_marker = "\226\128\139"
local function level(label)
  local indent = (label or ""):gsub("^" .. indent_marker, ""):match("^( *)↳")
  return indent and #indent / 4 + 1 or 0
end
local windows = lib.tabs(session)
local parent, parent_level = nil, 0
for i, tab in ipairs(windows) do
  for _, b in ipairs(tab.blocks) do
    if b.block_id == me then parent, parent_level = i, level(lib.label(tab, b)) end
  end
end
local label = indent_marker .. ("    "):rep(parent_level) .. "↳ " .. a.name .. (worktree and " (w)" or "")

-- Pane children stack in one column beside the parent (a row for above
-- and below), in spawn order, so the parent keeps half its pane however many
-- it starts (decision 015). The first splits the parent on the side asked.
-- If the other half of the parent's split holds only deeper-indented panes,
-- the next joins the end of that half instead, with an equal share of the
-- stack as it is then. Closing one leaves the rest as Rex collapses them.
local anchor, axis, side, ratio = me, split and split[1], split and split[2], 0.5
local function half(node)
  local s = node.split
  if not s then return end
  if s.before.block_id == me then return s.after, s.direction end
  if s.after.block_id == me then return s.before, s.direction end
  local found, dir = half(s.before)
  if found then return found, dir end
  return half(s.after)
end
local tab = split and parent and windows[parent]
local stack, across = nil, nil
for _, layer in ipairs(tab and tab.layers or {}) do
  if layer.layout and not stack then stack, across = half(layer.layout) end
end
if stack then
  -- A branch is a pane at the shallowest level in the half: a child, or a
  -- grandchild whose own parent has closed. Each branch holds one share.
  local labels, branches, top, others = {}, 0, math.huge, 0
  for _, b in ipairs(tab.blocks) do labels[b.block_id] = level(lib.label(tab, b)) end
  local function count(node)
    if node.split then count(node.split.before); count(node.split.after); return end
    local l = labels[node.block_id]
    if l <= parent_level then others = others + 1
    elseif l < top then top, branches = l, 1
    elseif l == top then branches = branches + 1 end
  end
  count(stack)
  if others == 0 then
    anchor, side, ratio = stack.block_id or stack.split.split_id, "after", branches / (branches + 1)
    axis = across == "horizontal" and "vertical" or "horizontal"
  end
end

local layout = rex.layout.block{
  flavor = "com.superlogical.terminal.shell",
  label = label,
  options = { command = argv, cwd = dir.path, exit = { on_completion = false } },
}
local created
if split then
  created = lib.call("session.new_split", {
    session_id = session, anchor_id = anchor, direction = axis, side = side, ratio = ratio, focus = false, layout = layout,
  })
else
  created = lib.call("session.new_window", { session_id = session, window_label = label, focus = false, layout = layout })
end
local window, block = created.window_id, created.block_ids[1]

-- Rex adds new tabs at the end. Move this one after the parent and the
-- subagents already under it (the deeper tabs that follow it). This runs last
-- and may fail, for example if that tab just closed: the tab then stays at
-- the end, and the subagent still has everything it needs.
if not split then
  local next_tab = (parent or #windows) + 1
  while windows[next_tab] and level(lib.label(windows[next_tab], windows[next_tab].blocks[1])) > parent_level do
    next_tab = next_tab + 1
  end
  if windows[next_tab] then
    rex.call("session.move_window", { session_id = session, window_id = window, before_window_id = windows[next_tab].id })
  end
end

print("started subagent: " .. tostring(a.name) .. "; message it with: " .. lib.send_command(block, "<message>"))
if worktree then
  print("branch: " .. worktree.branch)
  print("worktree: " .. worktree.path)
end
