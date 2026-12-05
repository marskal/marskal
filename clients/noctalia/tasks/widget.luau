local client = require("./lib/client.luau")

local snapshot = nil

local function countMode()
  local mode = noctalia.getConfig("count")
  if mode == "inbox" or mode == "both" then
    return mode
  end
  return "agenda"
end

local function render()
  barWidget.setGlyph(countMode() == "inbox" and "inbox" or "calendar")

  if snapshot == nil then
    barWidget.setText("…")
    barWidget.setTooltip(noctalia.tr("loading"))
    return
  end
  if snapshot.ok ~= true then
    barWidget.setText("!")
    barWidget.setGlyphColor("error", "script")
    barWidget.setColor("error", "script")
    barWidget.setTooltip(snapshot.message or noctalia.tr("failed"))
    return
  end

  local counts = snapshot.counts or {}
  local agenda = counts.agenda or 0
  local inbox = counts.inbox or 0
  local overdue = counts.overdue or 0
  local mode = countMode()
  local text = tostring(agenda)
  if mode == "inbox" then
    text = tostring(inbox)
  elseif mode == "both" then
    text = tostring(agenda) .. " · " .. tostring(inbox)
  end
  barWidget.setText(text)

  if mode ~= "inbox" and overdue > 0 then
    barWidget.setGlyphColor("error", "script")
    barWidget.setColor("error", "script")
  else
    barWidget.setGlyphColor("on_surface")
    barWidget.setColor("on_surface")
  end

  local rows = {}
  if mode ~= "inbox" then
    local items = snapshot.agenda or {}
    local shown = math.min(#items, 6)
    for i = 1, shown do
      table.insert(rows, { items[i].title or "", client.when(items[i]) })
    end
    if #items > shown then
      table.insert(rows, { noctalia.tr("more", { count = #items - shown }) })
    end
  end
  if mode ~= "agenda" then
    table.insert(rows, { noctalia.tr("inbox"), tostring(inbox) })
  end
  if #rows == 0 then
    barWidget.setTooltip(noctalia.tr("empty"))
  else
    barWidget.setTooltip(rows)
  end
end

noctalia.state.watch("snapshot", function(value)
  snapshot = value
  render()
end)

function update()
  snapshot = snapshot or noctalia.state.get("snapshot")
  render()
end

update()
