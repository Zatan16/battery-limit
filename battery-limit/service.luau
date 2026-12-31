--!nonstrict
-- Battery Limit service. Noctalia keeps only one panel open at a time, so the
-- built-in polkit prompt replaces the plugin panel while pkexec waits for the
-- password. This headless service watches the pending helper session and
-- reopens the panel once the helper has written its status or exited.

local PANEL_ID = "zayaan/battery-limit:panel"
local STATE_OPEN = "battery-limit.open"
local STATE_PENDING = "battery-limit.pending"
local POLL_MS = 200
local REOPEN_DELAY_TICKS = 3
local REOPEN_RETRY_TICKS = 10

noctalia.setUpdateInterval(POLL_MS)

local trackedBase = nil
local resultTicks = 0
local attemptedBase = nil
local attemptTicks = 0

local function readText(path)
  local text = noctalia.readFile(path)
  if type(text) == "string" then return text end
  return nil
end

local function hasResult(base)
  if noctalia.fileExists(base .. ".status") then return true end
  if noctalia.fileExists(base .. ".exit") then return true end
  local err = readText(base .. ".error")
  return err ~= nil and err ~= ""
end

local function reset()
  trackedBase = nil
  resultTicks = 0
  attemptedBase = nil
  attemptTicks = 0
end

function update()
  local pending = noctalia.state.get(STATE_PENDING)
  if type(pending) ~= "string" or pending == "" then
    reset()
    return
  end

  if pending ~= trackedBase then
    trackedBase = pending
    resultTicks = 0
    attemptedBase = nil
    attemptTicks = 0
  end

  if not hasResult(pending) then
    resultTicks = 0
    attemptedBase = nil
    attemptTicks = 0
    return
  end

  -- If the panel is still open (for example pkexec failed before showing the
  -- polkit prompt), its own update loop handles the result. Do not toggle it.
  if noctalia.state.get(STATE_OPEN) == true then
    noctalia.state.set(STATE_PENDING, nil)
    reset()
    return
  end

  if attemptedBase ~= pending then
    resultTicks = resultTicks + 1
    if resultTicks < REOPEN_DELAY_TICKS then return end
    attemptedBase = pending
    attemptTicks = 0
    noctalia.togglePanel(PANEL_ID)
    return
  end

  -- The reopened panel clears STATE_PENDING from onOpen once it adopts the
  -- session. Retry if the compositor/panel manager dropped the first toggle.
  attemptTicks = attemptTicks + 1
  if attemptTicks >= REOPEN_RETRY_TICKS then
    attemptTicks = 0
    noctalia.togglePanel(PANEL_ID)
  end
end
