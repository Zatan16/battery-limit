--!nonstrict
-- Bar widget for Battery Limit. Clicking opens the threshold panel.

local PANEL_ID = "zayaan/battery-limit:panel"

local function render()
  barWidget.setGlyph("battery-charging")
  barWidget.setTooltip("Battery Limit")
end

render()

function update()
  noctalia.setUpdateInterval(60000)
  render()
end

function onClick()
  noctalia.togglePanel(PANEL_ID)
end
