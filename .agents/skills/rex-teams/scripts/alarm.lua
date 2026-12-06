-- Set an alarm: a message to an agent, at a time or repeating.
--
--   rex do <skill>/scripts/alarm.lua in=SECONDS message='MESSAGE' [block=BLOCK]
--   rex do <skill>/scripts/alarm.lua every=SECONDS message='MESSAGE' [block=BLOCK]
--   rex do <skill>/scripts/alarm.lua list=true
--   rex do <skill>/scripts/alarm.lua cancel=ID
--
-- every= is at least 10 seconds; in= is any positive number. BLOCK
-- follows send.lua's name rule.
-- The target defaults to the calling agent. Alarms reach this host only, so
-- host=, like any argument not shown above, is refused. An alarm is a queued
-- message with a time; the postman delivers it as it does every message, by
-- the tick rule in ARCHITECTURE.md (Alarm). Like send.lua, this script
-- writes nothing: the postman queues and cancels alarms.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*[/\\])")
local lib = dofile(dir .. "lib.lua")
local postman = dofile(dir .. "postman.lua")
local mail = postman.mail
local a = lib.args("alarm.lua in=SECONDS|every=SECONDS message='MESSAGE' [block=BLOCK] | list=true | cancel=ID")
local need = lib.need

if a.list then
  local _, me = lib.me()
  for _, msg in ipairs(mail.list()) do
    if (msg.at or msg.every) and msg.from.block == me then
      print((msg.every and ("every " .. msg.every .. "s") or ("at " .. os.date("%H:%M:%S", msg.at)))
        .. " to " .. msg.to.name .. ": " .. msg.id .. "; it says: " .. msg.text)
    end
  end
  return
end

if a.cancel then
  local _, me = lib.me()
  postman.request("rex_teams.cancel", { id = tostring(a.cancel), from = me })
  print("cancelled: " .. tostring(a.cancel))
  return
end

local seconds = a["in"] or a.every
need(seconds ~= nil and not (a["in"] and a.every), lib.usage)
need(type(seconds) == "number" and seconds > 0, (a.every and "every" or "in") .. "= must be a positive number of seconds")
-- Timers round to whole seconds, so a shorter repeat could lose a tick.
need(not a.every or a.every >= 10, "every= must be at least 10 seconds")
need(a.message ~= nil, lib.usage)
local _, me = lib.me()
local r = postman.request("rex_teams.post", { id = lib.id(), from = me, to = a.block and tostring(a.block) or me,
  text = tostring(a.message), at = a["in"] and lib.from_now(a["in"]), every = a.every })
-- Nobody hears that an alarm to yourself can't be delivered.
local contract = r.block == me and "it arrives here" or "you'll hear back only if it can't be delivered"
print("alarm set for " .. r.name .. ": " .. r.id .. "; " .. contract .. ". Cancel it with: alarm.lua cancel=" .. r.id)
