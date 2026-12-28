-- Quotes the selection into the focused pane's input as Markdown, unsubmitted.
local terminal = "com.superlogical.terminal"

-- Rex can't return its selection and Claude Code and Codex copy only to the
-- pasteboard, so `save` snapshots it, and `take` waits for a copy, restores the
-- snapshot, and prints the copy. NSFileHandle writes UTF-8; the server sets no locale.
local pasteboard = [=[
ObjC.import("AppKit")
function run(argv) {
  const pb = $.NSPasteboard.generalPasteboard
  const out = s => $.NSFileHandle.fileHandleWithStandardOutput.writeData($(s).dataUsingEncoding($.NSUTF8StringEncoding))
  if (argv[0] === "save") {
    const items = []
    const all = pb.pasteboardItems
    for (let i = 0; i < all.count; i++) {
      const item = all.objectAtIndex(i), types = item.types, entry = []
      for (let j = 0; j < types.count; j++) {
        const type = types.objectAtIndex(j), data = item.dataForType(type)
        // A write-back would stop a password manager clearing a concealed item.
        if (type.js === "org.nspasteboard.ConcealedType") {
          out(JSON.stringify({ count: Number(pb.changeCount) }))
          return
        }
        if (!data.isNil()) entry.push([type.js, data.base64EncodedStringWithOptions(0).js])
      }
      items.push(entry)
    }
    out(JSON.stringify({ count: Number(pb.changeCount), items }))
    return
  }
  const saved = JSON.parse($.NSString.alloc.initWithDataEncoding($.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile, $.NSUTF8StringEncoding).js)
  const deadline = Date.now() + Number(argv[1])
  while (pb.changeCount <= saved.count) {
    if (Date.now() > deadline) return
    delay(0.01)
  }
  const text = pb.stringForType($.NSPasteboardTypeString)
  if (saved.items) {
    pb.clearContents
    pb.writeObjects($(saved.items.map(entry => {
      const item = $.NSPasteboardItem.alloc.init
      for (const [type, data] of entry) item.setDataForType($.NSData.alloc.initWithBase64EncodedStringOptions(data, 0), type)
      return item
    })))
  }
  if (!text.isNil()) out(text.js)
}
]=]

-- Held from the press to the paste after `pane.copy`, and used once: an older
-- snapshot would overwrite later copies.
local saved

-- These copy their own mouse selection on Cmd+C and ignore it without one.
-- Ctrl+C would interrupt them; other programs may read Cmd+C differently.
local copies_on_cmd_c = { claude = true, codex = true }

local function program(block_id)
  local info = rex.block.call(terminal, "process", { block_id = block_id })
  local process = info and info.foreground
  return process and (process.argv0 or process.name or ""):match("[^/]*$")
end

-- Pi tracks the mouse, and keeps its own selection, only in fullscreen.
local function tracks_mouse(block_id)
  local info = rex.block.call(terminal, "modes", { block_id = block_id })
  for _, mode in ipairs(info and info.modes or {}) do
    if mode.number == 1000 then return mode.set end
  end
  return false
end

local function selection(block_id)
  local snapshot = saved
  saved = nil
  if not snapshot then return "" end
  -- Rex's own selection (Shift-drag) is already copied; only Cmd+C waits.
  local cmd_c = copies_on_cmd_c[program(block_id)]
  if cmd_c then
    assert(rex.block.call(terminal, "input", { block_id = block_id, parts = { { key = "cmd+c" } } }))
  end
  local wait = cmd_c and "500" or "0"
  local result = rex.exec({ "osascript", "-l", "JavaScript", "-e", pasteboard, "take", wait }, { stdin = snapshot })
  return result and result.ok and result.stdout or ""
end

-- The newlines that leave a blank line between typed text and the quote, read
-- from the screen: two after text on the cursor's row, one when the cursor is
-- on a new line below text. Ignores the cursor cell, which can show a
-- placeholder's first letter, the `❯`/`›` prompt mark with Claude Code's
-- no-break space after it, and Starship's `∙` continuation mark. Typed text is
-- not above a `❯`/`›` mark, which starts the input, nor in the input box's top
-- border, which can carry Pi's working status or Claude Code's scroll count.
-- The area leaves the cursor cell out when nothing was drawn in it, as at
-- Codex's end of input.
local function separator(block_id)
  local function read(from)
    local screen = rex.block.call(terminal, "format", { block_id = block_id, area = { from = from, to = "cursor" } })
    return screen and screen.content or ""
  end
  local function has_text(line)
    line = line:gsub("\194\160", " "):gsub("^%s*❯", ""):gsub("^%s*›", ""):gsub("^%s*∙", "")
    return line:find("%S") ~= nil
  end
  local screen = read({ tag = "active", x = 0, y = 0 })
  local line = screen:match("[^\n]*$")
  local above = #line < #screen and screen:sub(1, -#line - 2):match("[^\n]*$") or nil
  local cell = read("cursor")
  if line:sub(-#cell) == cell then line = line:sub(1, -#cell - 1) end
  if has_text(line) then return "\n\n" end
  if not above or line:find("^%s*❯") or line:find("^%s*›") or above:find("^%s*─") or not has_text(above) then
    return ""
  end
  return "\n"
end

local function quote(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = (line:gsub("%s+$", ""))
  end
  while lines[1] == "" do table.remove(lines, 1) end
  while #lines > 0 and lines[#lines] == "" do table.remove(lines) end
  if #lines == 0 then return nil end
  -- Drop the program's left margin.
  local margin
  for _, line in ipairs(lines) do
    local lead = line ~= "" and line:match("^%s*")
    if lead and (not margin or #lead < #margin) then margin = lead end
  end
  for i, line in ipairs(lines) do
    lines[i] = line == "" and ">" or "> " .. line:sub(#margin + 1)
  end
  return lines
end

rex.action{
  name = "quote_selection",
  title = "Quote Selection into Prompt",
  args = { paste = "boolean?" },
  run = function(ctx, args)
    if not args.paste then
      saved = assert(rex.exec({ "osascript", "-l", "JavaScript", "-e", pasteboard, "save" })).stdout
      -- Queued actions run in order after this returns.
      rex.client.queue("pane.copy")
      rex.client.queue("quote_selection", { paste = true })
      return
    end
    local lines = quote(selection(ctx.block_id))
    if not lines then
      -- Fullscreen Pi keeps its own selection; the Pi extensions package
      -- quotes it on Alt+Shift+Q.
      if program(ctx.block_id) == "pi" and tracks_mouse(ctx.block_id) then
        assert(rex.block.call(terminal, "input", { block_id = ctx.block_id, parts = { { key = "alt+shift+q" } } }))
      end
      return
    end
    -- Enter submits, so blank lines separate the quote from typed text and the
    -- reply. One paste per line keeps Claude Code from collapsing it. Claude Code
    -- also inserts a paste ending in an image file name after the pastes that
    -- follow it, so a line is split at its last dot. The newline is a paste of its
    -- own because Codex adds a blank line after text and a newline pasted together
    -- onto a `> ` line.
    local before = separator(ctx.block_id)
    local parts = before ~= "" and { { paste = before } } or {}
    for _, line in ipairs(lines) do
      local head, tail = line:match("^(.*%.)(.+)")
      if head then parts[#parts + 1] = { paste = head } end
      parts[#parts + 1] = { paste = tail or line }
      parts[#parts + 1] = { paste = "\n" }
    end
    parts[#parts + 1] = { paste = "\n" }
    assert(rex.block.call(terminal, "input", { block_id = ctx.block_id, parts = parts }))
  end,
}
