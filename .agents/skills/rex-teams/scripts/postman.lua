-- One postman per Rex host is the only writer of rex-teams' files
-- (decision 014). Senders ask it, with client.perform (M.request), to queue
-- a message or cancel an alarm. It writes each message to outbox/<id>.json
-- in the root (lib.root), which also holds its delivery state: pasted_at,
-- and a recurring alarm's last tick, k. It delivers at once, then passes
-- over the outbox again at the soonest due time, and at least every 2 s,
-- oldest first per receiver; deleting a file cancels it. The postman is the
-- connected Rex client labelled M.label, and OSC 7577 lets Rex start it
-- again after a restart.
--
-- The save rule: save a message before its paste, and write the sender's
-- notice before removing the message. Whatever raises leaves the file as
-- it was on disk.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*[/\\])")
local lib = dofile(dir .. "lib.lua")
local M = {}
local mail = {}
M.mail = mail

-- The queue: validation, atomic files, and per-second posting order.
function mail.dir() return lib.path("outbox") end
function mail.file(id) return lib.path("outbox", id .. ".json") end

-- Write MSG atomically: a reader sees the old file or the new one. With
-- ONLY_IF_THERE, a file someone deleted stays deleted; returns false then.
function mail.write(msg, only_if_there)
  local path = mail.file(msg.id)
  if only_if_there then
    local f = io.open(path)
    if not f then return false end
    f:close()
  end
  lib.write(path .. ".tmp", rex.json.encode(msg))
  assert(os.rename(path .. ".tmp", path))
  return true
end

function mail.remove(id)
  os.remove(mail.file(id))
end

-- Message ID, or nil if it isn't queued. Every file is written whole by
-- mail.write, so one that isn't JSON was edited by hand: say which, and
-- stop.
local function read(id)
  local f = io.open(mail.file(id))
  if not f then return end
  local text = f:read("*a")
  f:close()
  local ok, msg = pcall(rex.json.decode, text)
  if not ok or type(msg) ~= "table" then
    error(mail.file(id) .. " isn't a message" .. (ok and "" or " (" .. tostring(msg) .. ")") .. ". Delete it", 0)
  end
  return msg
end

-- The queue, oldest first. Lua can't list a folder, so the caller's own
-- terminal lists the outbox.
local here
function mail.list()
  if not here then here = { lib.me() } end
  local r = lib.call("block.method", { session_id = here[1], block_id = here[2], method = "list_dir",
    args = { path = mail.dir(), files = true, limit = 10000 } })
  local out = {}
  for _, entry in ipairs(r.entries) do
    local id = entry.name:match("^(%d+%-%a+)%.json$")
    local msg = id and read(id)
    if msg then out[#out + 1] = msg end
  end
  -- SEQ preserves posting order within a whole second.
  table.sort(out, function(a, b)
    if a.posted ~= b.posted then return a.posted < b.posted end
    return a.seq < b.seq
  end)
  return out
end

local count = 0

-- A note from the postman to FROM, the sender of a message it's handling.
-- A notice never causes a notice of its own.
function mail.notice(from, text)
  local id, now = lib.id(), os.time()
  count = count + 1
  mail.write({ id = id, posted = now, seq = count, to = from, from = from,
    head = "[rex-teams postman · msg " .. id .. "] ", text = text })
end

function mail.post(o)
  local need = lib.need
  -- The ID names a file, so it can't be a path.
  need(type(o.id) == "string" and o.id:match("^%d+%-%a+$"), "the message has no valid ID")
  local text = o.text
  need(text:find("%S"), "the message is empty")
  -- A newline would submit half the message.
  need(not text:find("[\r\n]"), "the message must be one line. Put longer text in a file and attach it with file=")
  local to = o.to
  -- Rex resolves an empty query to some terminal.
  need(to:match("%S"), "block= is empty. Say who the message is for")
  local files = type(o.files) == "table" and o.files or { o.files }
  for _, file in ipairs(files) do
    need(type(file) == "string" and file ~= "", "file= must be a path or a list of paths")
  end
  need(#files == 0 or not lib.windows, "Windows can't send file= yet")

  local host = lib.host(o.host)
  local session, block = lib.target(host, to, o.from)
  local from_session, from_block = lib.target(nil, o.from)
  local paths = lib.locate(from_session, from_block, files)
  local id = o.id
  local name = lib.name(session, block, host)

  local inbox
  if #paths > 0 then
    inbox = lib.root_on(host, session, block) .. "/inbox/" .. block:gsub("^block:", "") .. "/" .. id
    local landed, names = {}, {}
    for _, file in ipairs(paths) do
      local name = need(file:match("([^/]+)/*$"), "file " .. file .. " is the root folder, which can't be sent")
      need(not names[name], "two files are named " .. name .. ". Send them in separate messages")
      names[name] = true
      landed[#landed + 1] = name
    end
    -- Before the text, so a report still ends with its close command.
    text = "[files in " .. inbox .. ": " .. table.concat(landed, ", ") .. "; delete that folder once you've read them] " .. text
  end
  local head
  if (o.at or o.every) and block == from_block then
    head = "[alarm you set · msg " .. id .. "] "
  else
    head = "[from " .. lib.name(from_session, from_block) .. " · msg " .. id .. ", who can't see this screen."
      .. " Reply by running: " .. lib.send_command(from_block, "<reply>", lib.host_id()) .. "] "
  end
  local now = os.time()
  count = count + 1
  mail.write({
    id = id, posted = now, seq = count,
    to = { host = host, block = block, name = name },
    from = { block = from_block },
    head = head, text = text,
    files = #paths > 0 and paths or nil, inbox = inbox,
    at = o.at, every = o.every, start = o.every and lib.from_now(0),
  })
  return { id = id, name = name, block = block }
end

-- Cancel alarm O.id, which O.from, a full block ID, set.
function mail.cancel(o)
  local id = o.id
  local msg = type(id) == "string" and id:match("^%d+%-%a+$") and read(id)
  lib.need(msg and (msg.at or msg.every) and msg.from.block == o.from,
    "you have no alarm " .. tostring(id) .. ". See yours with: alarm.lua list=true")
  mail.remove(id)
  return {}
end

M.script = dir .. "postman.lua"
M.command = { "rex", "do", M.script, "--args", "{}" } -- how Rex starts a postman

M.poll = 2 -- the most seconds between passes

-- Receivers ------------------------------------------------------------

-- The postman's one adapter over Rex's terminal calls: whether a receiver's
-- pane is there, the copy of its files, and the paste and Enter that
-- deliver to it. Nothing here reads the screen. An address is { host?,
-- block }: host a label from `rex hosts`, or nil for this host, and block a
-- full block ID. A tab can move to another session after a message is
-- posted, so each call asks Rex for the block's session now. The tests
-- stand in for M.pane.
local pane = {}
M.pane = pane

-- Whether the pane still exists with its program running, and if not,
-- why not. Rex keeps a pane open after its program exits, with the exit in
-- last_exit. Raises when Rex can't reach its host.
function pane.exists(addr)
  local found = lib.call("target.resolve", { queries = { addr.block }, kinds = { "block" } }, addr.host).results[1]
  if found.status ~= "resolved" then return false, "that pane is gone" end
  local session, block = found.target.session_id, found.target.block_id
  lib.attach(session, addr.host)
  if lib.call("block.method", { session_id = session, block_id = block, method = "process", args = {} }, addr.host).last_exit then
    return false, "its program has exited"
  end
  return true
end

-- Type TEXT, one line, into the pane: paste it, then press Enter. A paste
-- event lets the program tell the text from the Enter that submits it.
function pane.type(addr, text)
  local session, block = lib.target(addr.host, addr.block)
  lib.call("block.event", { session_id = session, block_id = block, event = { type = "paste", payload = { text = text } } }, addr.host)
  for _, action in ipairs({ "press", "release" }) do
    lib.call("block.event", { session_id = session, block_id = block, event = { type = "key", payload = {
      key = "enter", mods = "", consumed_mods = "", text = "\r", unshifted_codepoint = 13, composing = false, action = action,
    } } }, addr.host)
  end
end

-- Copy FILES into FOLDER, here: each named link as its target. Links
-- inside a folder stay links, as rex cp copies them.
local function copy(files, folder)
  lib.mkdir(folder)
  local argv = { "cp", "-RH" }
  for _, file in ipairs(files) do argv[#argv + 1] = file end
  argv[#argv + 1] = folder
  local r = rex.exec(argv)
  if not (r and r.ok) then error("can't copy the files to " .. folder .. ": " .. (r and r.stderr or ""), 0) end
end

-- Copy FILES, absolute paths here, into INBOX, the receiver's inbox
-- folder for one message. On this host that's a plain copy. To another
-- host it's one rex cp, which merges into a folder named as its
-- destination, even a symlink, but doesn't make a missing one. So the copy
-- goes to the deepest folder of INBOX's path that's there, and the stage
-- holds the rest of the path.
function pane.attach(addr, files, inbox)
  local host = addr.host
  if not host then return copy(files, inbox) end
  local session, block = lib.target(host, addr.block)
  local there, missing = inbox, {}
  while lib.call("block.method", { session_id = session, block_id = block, method = "list_dir", args = { path = there, limit = 1 } }, host).status == "missing" do
    table.insert(missing, 1, there:match("[^/]+$"))
    there = there:match("^(.*)/[^/]+$")
  end
  local stage = lib.path("stage", inbox:match("[^/]+$"))
  local ok, err = pcall(function()
    copy(files, stage .. "/" .. table.concat(missing, "/"))
    local r, err = rex.exec({ "rex", "-S", host, "cp", "-s", session, "-r", stage .. "/" .. missing[1], ":" .. there .. "/" }, { timeout = 600 })
    if not r then error("rex cp to " .. host .. ": " .. tostring(err), 0) end
    if not r.ok then
      error("rex cp to " .. host .. " failed (exit " .. tostring(r.code) .. "): " .. (r.stderr or ""):gsub("%s+$", ""), 0)
    end
  end)
  rex.exec({ "rm", "-rf", stage })
  if not ok then error(err, 0) end
end

-- Delivery -------------------------------------------------------------

-- The one failure rule: a message that can't be delivered for this many
-- seconds past due is dropped, and its sender hears once.
M.deadline = 600

-- Tell MSG's sender WHAT happened to it, quoting its text. The notice
-- rule: never for a message to yourself. A notice is to its sender too, so
-- it never causes one. A notice goes out at once, on the next pass.
local told
local function tell(msg, what)
  if msg.to.block == msg.from.block then return end
  told = true
  mail.notice(msg.from, "Message " .. msg.id .. " to " .. msg.to.name .. " " .. what .. ". It said: " .. msg.text)
end

-- ERR on one line, as a notice is, though Rex's errors can span several.
local function one_line(err)
  return (tostring(err):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- MSG can't go: its sender hears WHAT, and it's deleted.
local function give_up(msg, what)
  tell(msg, what)
  mail.remove(msg.id)
end

-- MSG is over, and is never tried again. WHAT, if set, is what went wrong;
-- its sender hears it. A recurring alarm drops only this tick, and a
-- deleted file stays deleted.
local function finish(msg, what)
  if what then
    print("postman: " .. msg.id .. " " .. what)
    tell(msg, what .. ". It won't be sent again")
  end
  if not msg.every then return mail.remove(msg.id) end
  msg.pasted_at = nil
  mail.write(msg, true)
end

-- Deliver MSG as far as it can go at NOW, os.time(). Returns true if MSG
-- is due and held, so the rest of its receiver's queue waits.
function M.deliver(msg, now)
  if msg.pasted_at then return finish(msg, "may not have arrived: the postman stopped between its paste and its Enter") end
  if msg.every then
    -- Tick k falls at start + k*every; overdue ticks collapse to the latest.
    -- The division can round just under a tick, so k is checked against that sum.
    local k = math.floor((now - msg.start) / msg.every)
    if msg.start + (k + 1) * msg.every <= now then k = k + 1 end
    if k <= (msg.k or 0) then return end
    msg.k = k
  elseif now < (msg.at or msg.posted) then
    return
  end

  local reached, there, why = pcall(pane.exists, msg.to)
  if not reached then
    -- The one failure rule. A recurring alarm's tick k fell due at start + k*every.
    local due_at = msg.every and msg.start + msg.k * msg.every or msg.at or msg.posted
    if now - due_at < M.deadline then return true end -- held
    return finish(msg, ("can't be delivered: Rex couldn't reach it for %g minutes after it was due: %s"):format(M.deadline / 60, one_line(there)))
  end
  if not there then return give_up(msg, "can't be delivered: " .. why) end
  if msg.files then
    local copied, err = pcall(pane.attach, msg.to, msg.files, msg.inbox)
    if not copied then return give_up(msg, "wasn't sent, because its files couldn't be copied: " .. one_line(err)) end
  end

  -- Saved first, so a postman that stops mid-paste never pastes it again,
  -- and a message its sender deleted isn't pasted.
  msg.pasted_at = now
  if not mail.write(msg, true) then return end
  local ok, err = pcall(pane.type, msg.to, msg.head .. msg.text)
  if ok then return finish(msg) end
  finish(msg, "may not have arrived: " .. one_line(err))
end

-- Singleton ------------------------------------------------------------

-- The label of the sessions that belong to rex-teams alone.
M.session = "rex-teams"
-- The live postman's client label. It follows the session's, so a renamed
-- copy (the bakeoff's) never asks this one.
M.label = M.session .. " postman"

-- The live postman's client ID, or nil. A killed postman's client lingers,
-- lost, with its label, so only a connected one counts.
function M.client()
  for _, c in ipairs(lib.call("client.list", {}).clients or {}) do
    if c.info and c.info.label == M.label and (c.connection_state or "connected") == "connected" then return c.client_id end
  end
end

M.tidy_every = 3600 -- seconds between cleanups
M.grace = 600 -- seconds a closed block's inbox is kept

-- The cleanup (decision 012). Each file's owner removes it when its job is
-- done; this reclaims what's left. It closes every block in the rex-teams
-- sessions (labels can repeat, so all of them) that isn't running `rex`:
-- dead postmen, losers, and postmen a Rex restart brought back as shells.
-- A postman that's starting already runs `rex`, so it stays. It removes
-- the stage, since copies run in the pass, as this does, so what's there
-- was cut short. And it removes inbox/<block> once the block is gone and
-- the folder hasn't changed for M.grace, so an inbox written just before
-- its block is listed stays. Windows has no find or rm, so it sweeps no
-- folders yet.
function M.tidy()
  for _, s in ipairs(lib.call("session.list", {}).sessions) do
    if s.label == M.session then
      lib.attach(s.session_id)
      for _, b in ipairs(lib.call("session.list_blocks", { session_id = s.session_id }).blocks) do
        local asked, p = pcall(lib.call, "block.method", { session_id = s.session_id, block_id = b.block_id, method = "process", args = {} })
        -- A block Rex can't ask about, such as one that closed since it was
        -- listed, is skipped until the next cleanup.
        if asked and (p.last_exit or not p.foreground or p.foreground.name ~= "rex") then
          lib.call("block.close", { session_id = s.session_id, block_id = b.block_id })
        end
      end
    end
  end
  if lib.windows then return end
  rex.exec({ "rm", "-rf", lib.path("stage") })
  local inbox = lib.path("inbox")
  -- A folder nothing has written isn't made (decision 014 item 10).
  local made = io.open(inbox)
  if not made then return end
  made:close()
  local old = assert(rex.exec({ "find", inbox, "-mindepth", "1", "-maxdepth", "1", "-mmin", "+" .. M.grace / 60 }))
  lib.need(old.ok, "can't list " .. inbox .. ": " .. tostring(old.stderr))
  for path in old.stdout:gmatch("[^\n]+") do
    local block = "block:" .. path:sub(#inbox + 2)
    if lib.call("target.resolve", { queries = { block }, kinds = { "block" } }).results[1].status ~= "resolved" then
      rex.exec({ "rm", "-rf", path })
    end
  end
end

-- Start a postman in a new block in the rex-teams session, made if it's
-- missing, and return how to tell that it failed: a function that raises
-- once the block's program has exited. A postman that finds another closes
-- its own block, so that's no failure.
local function start()
  local session
  for _, s in ipairs(lib.call("session.list", {}).sessions) do
    if s.label == M.session and not session then session = s.session_id end
  end
  session = session or lib.call("session.create", { label = M.session }).session_id
  lib.attach(session)
  local block = lib.call("session.new_block", {
    session_id = session,
    flavor = "com.superlogical.terminal.shell",
    -- A postman that stops leaves its block, and its error, in place.
    options = { command = M.command, exit = { on_completion = false } },
  }).block_id
  return function()
    local asked, p = pcall(lib.call, "block.method", { session_id = session, block_id = block, method = "process", args = {} })
    if asked and p.last_exit then
      error("the postman didn't start, so nothing was done. See why with: rex capture -s " .. session .. " -b " .. block, 0)
    end
  end
end

M.budget = 60 -- seconds a request keeps trying

-- Ask the postman to do ACTION with ARGS, and return its answer. With no
-- postman, start one and wait for it. A request that may not have reached
-- it goes again unchanged; ARGS.id, the sender's, lets the postman do it
-- once. Raises what the postman refused, or why it couldn't be asked.
-- Only rex.call: a sender writes nothing, so it works in a sandbox.
function M.request(action, args)
  local waited, pause, failed = 0, 0.02, nil
  local last = "no postman answered"
  while waited < M.budget do
    local client = M.client()
    if client then
      local r, err = rex.call("client.perform", { client_id = client, action = action, args = args, timeout_ms = 8000 })
      if r then
        local result = r.result or {}
        if result.refused then error(result.refused, 0) end
        return result
      end
      last = tostring(err)
      local retry
      for _, why in ipairs({ "code=client_unavailable", "code=timeout", "code=not_found", "timed out" }) do
        if last:find(why, 1, true) then retry = true end
      end
      if not retry then error(last, 0) end
      pause = math.min(0.5, pause * 2)
    else
      if failed then failed() else failed = start() end
      pause = 0.05
    end
    local nap = pause * (0.5 + math.random() / 2)
    rex.sleep(nap)
    waited = waited + nap
  end
  error(("the postman didn't answer within %ds, so nothing was done: %s"):format(M.budget, last), 0)
end

-- The lock a starting postman holds while it checks for another and takes
-- the label, so two that start at once don't both deliver. It's held for
-- two Rex calls, so one held for 10 s was left by a postman that was
-- killed: break it.
local lock_path = lib.path("postman.lock")
local function unlock()
  rex.exec(lib.windows and { "cmd", "/c", "rmdir", lock_path } or { "rmdir", lock_path })
end
local function lock()
  lib.mkdir(lib.root)
  local waited = 0
  while not assert(rex.exec(lib.windows and { "cmd", "/c", "mkdir", lock_path } or { "mkdir", lock_path })).ok do
    if waited >= 10 then
      print("postman: breaking a lock held for 10s: " .. lock_path)
      unlock()
    end
    rex.sleep(0.05)
    waited = waited + 0.05
  end
end

-- OSC 7577 -------------------------------------------------------------

-- Tell Rex how to start the postman again (OSC 7577): M.command, each word
-- in base64. The owner is this `rex do`, the shell's parent. The token
-- stays in the shell's environment, never on a command line. Rex doesn't
-- resume programs on Windows.
function M.report()
  if lib.windows then return end
  if not os.getenv("OSC7577_TOKEN") then error("postman failed: OSC7577_TOKEN isn't set, so Rex can't resume the postman", 0) end
  local r = assert(rex.exec({ "sh", "-c", [[
time=$1; shift; argv=
for word; do argv="$argv${argv:+,}$(printf %s "$word" | base64 | tr -d '\n')"; done
body="pid=$PPID:time=$time:argv=$argv"
printf "%s:mac=" "$body"
printf "%s:%s" "$body" "$OSC7577_TOKEN" | sha256sum | cut -c1-64]], "sh", tostring(os.time()), unpack(M.command) }))
  local body = r.ok and r.stdout:match("^(pid=%d+:.*:mac=%x+)%s*$")
  if not body then
    error("postman failed: its OSC 7577 report failed: " .. tostring(r.stderr ~= "" and r.stderr or r.stdout), 0)
  end
  io.stdout:write("\27]7577;", body, "\27\\")
  io.stdout:flush()
end

-- Requests -------------------------------------------------------------------

-- What the postman does for a sender. Each takes the request's ARGS and
-- returns the answer; what it raises is refused, and nothing was done.
M.actions = { ["rex_teams.post"] = mail.post, ["rex_teams.cancel"] = mail.cancel }

-- The answers of the last 10 minutes, by action and the sender's ID, so a
-- retried request is done once (decision 014 item 2). A postman that dies
-- between its write and its answer can double a message; that's rare and
-- accepted.
M.remember = 600
local answers = {}
local function answer(action, args)
  local now = os.time()
  for key, a in pairs(answers) do
    if now - a.at >= M.remember then answers[key] = nil end
  end
  local key = action .. " " .. tostring(args.id)
  if answers[key] then return answers[key].result end
  if not M.actions[action] then return { refused = "the postman has no action " .. tostring(action) } end
  local done, result = pcall(M.actions[action], args)
  if not done then return { refused = one_line(result) } end
  answers[key] = { at = now, result = result }
  return result
end

-- The worker ---------------------------------------------------------------

function M.run()
  local me_session, me = lib.me()
  local tidied_at
  -- At start, then hourly. A failed cleanup mustn't stop delivery.
  local function tidy()
    tidied_at = os.time()
    local tidied, err = pcall(M.tidy)
    if not tidied then print("postman: cleanup failed: " .. tostring(err)) end
  end

  local said -- the error the last pass stopped on
  local timer, pass
  -- One timer: the next pass, in SECONDS.
  local function arm(seconds)
    if timer then timer:cancel() end
    timer = rex.after(seconds, pass)
  end
  pass = function()
    if os.time() - tidied_at >= M.tidy_every then tidy() end
    local queue = {}
    told = false
    local ok, err = pcall(function()
      queue = mail.list()
      -- A receiver is held once a message to it is due and isn't over, so
      -- its messages arrive in order.
      local held = {}
      for _, msg in ipairs(queue) do
        local key = (msg.to.host or "") .. " " .. msg.to.block
        if not held[key] then
          local done, holds = pcall(M.deliver, msg, os.time())
          -- Its file is as it was, so the next pass tries it again, before
          -- the rest of its queue.
          if not done then print("postman: " .. msg.id .. ": " .. tostring(holds)) end
          held[key] = not done or holds
        end
      end
    end)
    -- A file someone broke stops every pass until it's deleted: say so once.
    if ok then
      said = nil
    elseif err ~= said then
      print("postman: " .. tostring(err))
      said = err
    end
    -- The next pass is when the soonest message falls due (P3's option C),
    -- and within M.poll, for files an earlier postman left and for retries.
    local now = os.time()
    local soonest = now + M.poll
    for _, msg in ipairs(queue) do
      local due_at = math.ceil(msg.every and msg.start + ((msg.k or 0) + 1) * msg.every or msg.at or msg.posted)
      if due_at > now and due_at < soonest then soonest = due_at end
    end
    arm(told and 0 or soonest - now)
  end

  -- A request is answered, then delivered at once. The handler is in place
  -- before the postman takes its label, so no request finds it deaf.
  rex.on("client_perform_requested", function(_, e)
    local result = answer(e.action, type(e.args) == "table" and e.args or {})
    arm(0)
    lib.call("client.reply", { call_id = e.call_id, result = result })
  end)

  -- It reports first, so a postman whose report fails never counts.
  M.report()
  lock()
  local other = M.client()
  if not other then lib.call("client.set_label", { label = M.label }) end
  unlock()
  if other then
    print("postman: another postman is running")
    lib.call("block.close", { session_id = me_session, block_id = me })
    return rex.stop(0)
  end
  tidy()
  lib.mkdir(mail.dir())
  print("postman: delivering " .. mail.dir())
  pass()
end

if debug.getinfo(2) then return M end
M.run()
