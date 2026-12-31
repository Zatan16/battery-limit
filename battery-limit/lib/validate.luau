--!nonstrict
-- Pure input normalisation for the Battery Limit panel. Kept separate from the
-- panel entry so it can be tested without the Noctalia host.

local M = {}

local function trim(text)
  local value = tostring(text or "")
  value = string.gsub(value, "^%s+", "")
  value = string.gsub(value, "%s+$", "")
  return value
end

-- Returns the canonical argument for `battery-limit`, or nil plus an error.
-- 0 is accepted as an input spelling of "off" because the NixOS command only
-- accepts 1-99, 100 or off. 100 is passed through as-is (it clears the limit).
function M.normalize(raw)
  local text = trim(raw)
  if text == "" then
    return nil, "Enter a number from 0 to 100, or off."
  end

  if string.lower(text) == "off" then
    return "off"
  end

  if not string.match(text, "^%d+$") then
    return nil, "Enter a whole number from 0 to 100, or off."
  end

  local n = tonumber(text)
  if not n or n < 0 or n > 100 then
    return nil, "Enter a number from 0 to 100, or off."
  end

  if n == 0 then
    return "off"
  end

  return tostring(math.floor(n))
end

return M
