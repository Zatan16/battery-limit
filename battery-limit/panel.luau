--!nonstrict
-- Battery Limit panel. Opens one privileged helper session through pkexec,
-- displays `battery-limit status`, then sends the chosen threshold through a
-- file-based request/response protocol.

local validate = require("./lib/validate.luau")

local UPDATE_MS = 200
local FRAME_POLL_MS = 150
local MUTED = "on_surface_variant"
local STATE_OPEN = "battery-limit.open"
local STATE_PENDING = "battery-limit.pending"

-- Panels tick update() once per second; ask for those ticks and use frame ticks
-- only while actively polling an authentication prompt or an applied request.
panel.setWantsSecondTicks(true)

local open = false
local phase = "idle" -- idle | starting | ready | applying | failed
local base = nil
local statusText = nil
local failureText = nil
local noticeKind = nil
local noticeText = nil
local inputText = ""
local inputError = nil
local inputGen = 0
local sessionCounter = 0
local frameAccum = 0

local startSession
local submit

local function trim(text)
  local value = tostring(text or "")
  value = string.gsub(value, "^%s+", "")
  value = string.gsub(value, "%s+$", "")
  return value
end

local function setOpenState(isOpen)
  noctalia.state.set(STATE_OPEN, isOpen)
end

local function setPendingState(value)
  noctalia.state.set(STATE_PENDING, value)
end

local function readText(path)
  if not path then return nil end
  local text = noctalia.readFile(path)
  if type(text) == "string" then return text end
  return nil
end

local function splitLines(text)
  local lines = {}
  for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
    table.insert(lines, line)
  end
  while #lines > 0 and lines[#lines] == "" do
    table.remove(lines)
  end
  return lines
end

local function cleanupOldSessions(runDir, currentBase)
  local names = noctalia.listDir(runDir)
  if type(names) ~= "table" then return end

  local seen = {}
  for _, name in ipairs(names) do
    if type(name) == "string" then
      local prefix = string.match(name, "^(session%-[%w_%-]+)%.")
      if prefix then
        local oldBase = runDir .. "/" .. prefix
        if oldBase ~= currentBase and not seen[oldBase] then
          seen[oldBase] = true
          local exitExists = noctalia.fileExists(oldBase .. ".exit")
          local quitExists = noctalia.fileExists(oldBase .. ".quit")
          if exitExists or quitExists then
            for _, other in ipairs(names) do
              if type(other) == "string" and string.sub(other, 1, #prefix + 1) == prefix .. "." then
                local suffix = string.sub(other, #prefix + 1)
                if exitExists or (suffix ~= ".quit" and suffix ~= ".exit") then
                  noctalia.removeFile(runDir .. "/" .. other)
                end
              end
            end
          end
        end
      end
    end
  end
end

local function quitSession()
  if base then
    noctalia.writeFile(base .. ".quit", "quit\n")
  end
end

local function noticeRow(kind, text, key)
  local color = kind == "error" and "error" or "primary"
  local glyph = kind == "error" and "alert-circle" or "info-circle"
  return ui.row({
    key = key or ("notice-" .. tostring(kind)),
    gap = 8,
    align = "center",
    padding = 10,
    radius = 10,
    fill = color .. "/0.12",
  }, {
    ui.glyph({ name = glyph, size = 16, color = color }),
    ui.label({ text = text, fontSize = 12, flexGrow = 1, maxLines = 6 }),
  })
end

local function readExitCode()
  if not base or not noctalia.fileExists(base .. ".exit") then return nil end
  local text = readText(base .. ".exit")
  if not text then return "?" end
  text = trim(text)
  if text == "" then return "?" end
  return text
end

local function exitFailureMessage(code)
  local message
  if code == "126" or code == "127" then
    message = "Authentication was cancelled or failed"
  else
    message = "The privileged helper exited unexpectedly"
  end

  local launch = base and readText(base .. ".launch") or nil
  if launch then
    launch = trim(launch)
    local last = string.match(launch, "([^\n]+)%s*$")
    if last and last ~= "" then
      return message .. ": " .. last
    end
  end
  return message .. " (exit " .. tostring(code) .. ")."
end

local function failWith(message)
  phase = "failed"
  failureText = message
  noticeKind = nil
  noticeText = nil
  setPendingState(nil)
  render()
end

local function statusContent()
  local children = {}
  if statusText and statusText ~= "" then
    local lines = splitLines(statusText)
    local number = 0
    for _, line in ipairs(lines) do
      if line ~= "" then
        number = number + 1
        local header = string.match(line, "^==.*==$") ~= nil
        table.insert(children, ui.label({
          key = "status-line-" .. tostring(number),
          text = line,
          fontSize = 12,
          fontWeight = header and "bold" or nil,
          color = header and "primary" or "on_surface",
          maxLines = 3,
        }))
      end
    end
    if #children > 0 then return children end
  end

  if phase == "starting" then
    table.insert(children, ui.row({ key = "waiting", gap = 10, align = "center", paddingV = 8 }, {
      ui.glyph({ name = "lock", size = 20, color = "primary" }),
      ui.column({ key = "waiting-text", gap = 2, flexGrow = 1 }, {
        ui.label({ text = "Waiting for authentication…", fontSize = 14, fontWeight = "bold" }),
        ui.label({
          text = "Enter your password in the polkit prompt to start a privileged session.",
          fontSize = 12,
          color = MUTED,
          maxLines = 3,
        }),
      }),
    }))
  elseif phase == "failed" then
    table.insert(children, ui.column({ key = "failed-placeholder", align = "center", gap = 8, paddingV = 20 }, {
      ui.glyph({ name = "alert-circle", size = 28, color = "error" }),
      ui.label({ text = "No status available yet.", fontSize = 13, color = MUTED }),
    }))
  else
    table.insert(children, ui.label({ text = "No status available.", fontSize = 12, color = MUTED }))
  end
  return children
end

function render()
  if not open then return end

  local body = {}

  table.insert(body, ui.row({ key = "header", gap = 8, align = "center" }, {
    ui.glyph({ name = "battery-charging", size = 20, color = "primary" }),
    ui.label({ text = "Battery Limit", fontSize = 18, fontWeight = "bold", color = "primary", flexGrow = 1 }),
    ui.button({
      key = "close",
      glyph = "x",
      variant = "ghost",
      tooltip = "Close (Esc)",
      onClick = function() panel.close() end,
    }),
  }))

  table.insert(body, ui.column({
    key = "status-card",
    flexGrow = 1,
    padding = 12,
    gap = 6,
    fill = "surface_container",
    radius = 12,
    border = "outline_variant",
    borderWidth = 1,
  }, {
    ui.row({ key = "status-title", align = "center", gap = 6 }, {
      ui.glyph({ name = "list", size = 14, color = "primary" }),
      ui.label({
        text = "Current status",
        fontSize = 12,
        fontWeight = "bold",
        color = MUTED,
      }),
    }),
    ui.scroll({ key = "status-scroll", flexGrow = 1, gap = 4 }, statusContent()),
  }))

  if phase == "failed" then
    table.insert(body, noticeRow("error", failureText or "The privileged session failed.", "failure-notice"))
    table.insert(body, ui.row({ key = "failed-actions", gap = 8, align = "center", justify = "end" }, {
      ui.button({
        key = "retry",
        text = "Retry authentication",
        glyph = "refresh",
        variant = "primary",
        controlSize = "sm",
        onClick = function() startSession() end,
      }),
    }))
  else
    if noticeText then
      table.insert(body, noticeRow(noticeKind or "ok", noticeText, "action-notice"))
    end

    if phase == "ready" or phase == "applying" then
      local submitting = phase == "applying"
      table.insert(body, ui.row({ key = "input-row", gap = 8, align = "center" }, {
        ui.input({
          key = "value-" .. tostring(inputGen),
          flexGrow = 1,
          value = inputText,
          placeholder = "1–99, 100, 0, or off",
          fontSize = 14,
          controlSize = "md",
          submitOnEnter = true,
          focus = not submitting,
          enabled = not submitting,
          onChange = function(value)
            inputText = value
            if inputError then
              inputError = nil
              render()
            end
          end,
          onSubmit = function(value)
            inputText = value
            submit()
          end,
        }),
        ui.button({
          key = "apply",
          text = submitting and "Applying…" or "Apply",
          variant = "primary",
          controlSize = "md",
          enabled = not submitting,
          onClick = function() submit() end,
        }),
      }))

      if inputError then
        table.insert(body, ui.row({ key = "input-error", gap = 6, align = "center" }, {
          ui.glyph({ name = "alert-circle", size = 14, color = "error" }),
          ui.label({ text = inputError, fontSize = 12, color = "error", flexGrow = 1, maxLines = 2 }),
        }))
      else
        table.insert(body, ui.label({
          key = "input-hint",
          text = "Enter a whole number from 0 to 100, or off. 0, 100, and off disable the limit.",
          fontSize = 11,
          color = MUTED,
          maxLines = 2,
        }))
      end
    end
  end

  panel.setNeedsFrameTick(phase == "starting" or phase == "applying")
  panel.render(ui.column({ gap = 10, flexGrow = 1, padding = 4 }, body))
end

local function applyResponse(resp)
  if base then noctalia.removeFile(base .. ".response") end

  local nl = string.find(resp, "\n", 1, true)
  local kind, reply
  if nl then
    kind = string.sub(resp, 1, nl - 1)
    reply = string.sub(resp, nl + 1)
  else
    kind = resp
    reply = ""
  end
  kind = trim(kind)
  reply = string.gsub(reply, "\n+$", "")

  if base then
    local fresh = readText(base .. ".status")
    if fresh then statusText = fresh end
  end

  if kind == "ok" then
    noticeKind = "ok"
    noticeText = reply ~= "" and reply or "Battery limit updated."
    inputText = ""
    inputError = nil
  else
    noticeKind = "error"
    noticeText = reply ~= "" and reply or "battery-limit failed."
    inputError = nil
  end

  inputGen = inputGen + 1
  phase = "ready"
end

submit = function(raw)
  if phase ~= "ready" or not base then return end
  if type(raw) == "string" then inputText = raw end

  noticeKind = nil
  noticeText = nil

  local value, err = validate.normalize(inputText)
  if not value then
    inputError = err
    render()
    return
  end
  inputError = nil

  if noctalia.fileExists(base .. ".response") then
    noctalia.removeFile(base .. ".response")
  end

  local tmpPath = base .. ".request.new"
  local written, writeErr = noctalia.writeFile(tmpPath, value .. "\n")
  if not written then
    noticeKind = "error"
    noticeText = "Could not send the request: " .. tostring(writeErr or "unknown error")
    render()
    return
  end

  local renamed, renameErr = noctalia.renameFile(tmpPath, base .. ".request")
  if not renamed then
    noctalia.removeFile(tmpPath)
    noticeKind = "error"
    noticeText = "Could not send the request: " .. tostring(renameErr or "unknown error")
    render()
    return
  end

  phase = "applying"
  render()
end

startSession = function()
  if not open then return end

  local pluginDir = noctalia.pluginDir()
  local dataDir, dataErr = noctalia.pluginDataDir()
  if not pluginDir or not dataDir then
    phase = "failed"
    failureText = "Could not locate plugin directories: " .. tostring(dataErr or "unknown error")
    render()
    return
  end

  local helperPath = pluginDir .. "/scripts/battery-limit-helper.sh"
  if not noctalia.fileExists(helperPath) then
    phase = "failed"
    failureText = "The battery-limit helper script is missing from the plugin."
    render()
    return
  end

  local runDir = dataDir .. "/run"
  local made, mkdirErr = noctalia.mkdirAll(runDir)
  if not made then
    phase = "failed"
    failureText = "Could not create the plugin run directory: " .. tostring(mkdirErr or "unknown error")
    render()
    return
  end

  if base then quitSession() end

  phase = "starting"
  statusText = nil
  failureText = nil
  noticeKind = nil
  noticeText = nil
  inputError = nil
  inputText = ""
  inputGen = inputGen + 1

  sessionCounter = sessionCounter + 1
  local stamp = math.floor((noctalia.nowMs and noctalia.nowMs()) or (os.time() * 1000))
  local id = string.format("%d-%d", stamp, sessionCounter)
  base = runDir .. "/session-" .. id

  cleanupOldSessions(runDir, base)

  local pkexec = "/run/wrappers/bin/pkexec"
  if not noctalia.fileExists(pkexec) then pkexec = "pkexec" end
  local bash = "/run/current-system/sw/bin/bash"
  if not noctalia.fileExists(bash) then bash = "/bin/sh" end

  local launcher = '"$1" "$2" "$3" "$4" "$5" 2>"$6.launch"; rc=$?; printf "%s\\n" "$rc" > "$6.exit.tmp" 2>/dev/null && mv -f "$6.exit.tmp" "$6.exit" 2>/dev/null; exit 0'

  setPendingState(base)
  noctalia.setUpdateInterval(UPDATE_MS)
  local accepted = noctalia.runAsync({
    "/bin/sh", "-c", launcher,
    "sh", pkexec, bash, helperPath, runDir, id, base,
  })
  if not accepted then
    setPendingState(nil)
    phase = "failed"
    failureText = "Could not launch pkexec."
    render()
    return
  end

  render()
end

local function pollSession()
  if not base then return false end

  if phase == "starting" then
    local err = readText(base .. ".error")
    if err and trim(err) ~= "" then
      failWith(trim(err))
      return true
    end

    local st = readText(base .. ".status")
    if st then
      statusText = st
      phase = "ready"
      inputGen = inputGen + 1
      setPendingState(nil)
      render()
      return true
    end

    local code = readExitCode()
    if code then
      failWith(exitFailureMessage(code))
      return true
    end
  elseif phase == "ready" or phase == "applying" then
    local err = readText(base .. ".error")
    if err and trim(err) ~= "" then
      failWith(trim(err))
      return true
    end

    if phase == "applying" then
      local resp = readText(base .. ".response")
      if resp then
        applyResponse(resp)
        render()
        return true
      end
    end

    local code = readExitCode()
    if code then
      if phase == "applying" then
        local resp = readText(base .. ".response")
        if resp then
          applyResponse(resp)
          render()
          return true
        end
      end
      failWith("The privileged session ended (exit " .. tostring(code) .. "). Reopen the panel and authenticate again.")
      return true
    end
  end

  return false
end

function onOpen(_context)
  open = true
  frameAccum = 0
  setOpenState(true)

  if base and phase == "starting" then
    -- Reopened by the service after the polkit prompt finished. Adopt the
    -- existing helper session instead of starting another password prompt.
    if not pollSession() then render() end
    return
  end

  if base and (phase == "ready" or phase == "applying") then
    render()
    return
  end

  startSession()
end

function onClose()
  open = false
  frameAccum = 0
  panel.setNeedsFrameTick(false)
  setOpenState(false)

  if phase == "starting" then
    -- Noctalia has a single active panel: the built-in polkit prompt replaces
    -- our panel while waiting for the password. Keep the session alive so the
    -- service can reopen the panel once authentication succeeds or fails.
    return
  end

  if base then quitSession() end
  base = nil
  phase = "idle"
  statusText = nil
  failureText = nil
  noticeKind = nil
  noticeText = nil
  inputError = nil
  inputText = ""
  setPendingState(nil)
end

function onExit(_signal, _reason)
  open = false
  frameAccum = 0
  panel.setNeedsFrameTick(false)
  setOpenState(false)
  if base then quitSession() end
  base = nil
  phase = "idle"
  setPendingState(nil)
end

function update()
  if not open or not base then return end
  pollSession()
end

function onFrameTick(deltaMs)
  if not open or not base then return end
  if phase ~= "starting" and phase ~= "applying" then return end
  local delta = tonumber(deltaMs) or 16
  if delta < 0 then delta = 0 end
  frameAccum = frameAccum + delta
  if frameAccum < FRAME_POLL_MS then return end
  frameAccum = 0
  pollSession()
end
