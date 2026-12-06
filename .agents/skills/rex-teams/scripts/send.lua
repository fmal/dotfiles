-- Send a one-line message to another agent's Rex terminal.
--
--   rex do <skill>/scripts/send.lua [host=HOST] block=BLOCK message='MESSAGE' [file=PATH]
--
-- BLOCK is a block ID, its last 6+ characters, or a name as team.lua shows
-- it. HOST is a label from `rex hosts` or a Rex host ID; leave it out for
-- this host. send.lua writes nothing: the postman queues the message,
-- types it in at once and tells you if it can't. It arrives as
--   [from <your name> · msg <id>, who can't see this screen. Reply by running: <command>] MESSAGE
-- so the other agent knows who wrote and how to answer, even if it has never
-- heard of this skill. Without "can't see this screen", agents tend to answer
-- in their own pane, where nobody reads it.
--
-- file= attaches a file or folder, copied into the receiver's inbox before
-- the message goes; for several, pass --args '{"block":…,"message":…,"file":["a","b"]}'.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*[/\\])")
local lib = dofile(dir .. "lib.lua")
local postman = dofile(dir .. "postman.lua")
local a = lib.args("send.lua [host=HOST] block=BLOCK message='MESSAGE' [file=PATH]")
lib.need(a.message ~= nil and a.block ~= nil, lib.usage)
local r = postman.request("rex_teams.post", { id = lib.id(), from = lib.block(), to = tostring(a.block), host = a.host and tostring(a.host),
  text = tostring(a.message), files = a.file })
print("queued for " .. r.name .. ": " .. r.id .. "; you'll hear back only if it can't be delivered")
