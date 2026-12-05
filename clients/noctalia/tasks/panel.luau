local client = require("./lib/client.luau")

local snapshot = nil
local pending = {}
local open = false

local function render()
  if not open then
    return
  end

  if snapshot == nil then
    panel.render(ui.label({ text = noctalia.tr("loading") }))
    return
  end
  if snapshot.ok ~= true then
    panel.render(ui.column({ padding = 16, gap = 8 }, {
      ui.label({ text = noctalia.tr("today"), fontWeight = "bold" }),
      ui.label({ text = snapshot.message or noctalia.tr("failed"), maxLines = 4 }),
    }))
    return
  end

  local items = snapshot.agenda or {}
  local rows = {}
  if #items == 0 then
    table.insert(rows, ui.label({ text = noctalia.tr("empty"), color = "on_surface" }))
  end
  for _, item in ipairs(items) do
    local id = tostring(item.id or "")
    local late = client.overdue(item)
    local children = {
      ui.button({
        key = id .. ":done",
        glyph = "circle",
        variant = "ghost",
        controlSize = "sm",
        tooltip = noctalia.tr("mark_done"),
        enabled = pending[id] ~= true,
        onClick = function()
          complete(id)
        end,
      }),
      ui.label({
        text = item.title or "",
        maxLines = 1,
        flexGrow = 1,
      }),
    }
    if item.flagged == true then
      table.insert(children, ui.glyph({
        name = "flag",
        size = 14,
        color = "primary",
      }))
    end
    table.insert(children, ui.label({
      text = client.when(item),
      color = late and "error" or "on_surface",
      fontSize = 12,
    }))
    local row = {
      key = id,
      gap = 8,
      align = "center",
    }
    if type(item.project) == "string" and item.project ~= "" then
      row.tooltip = item.project
    end
    table.insert(rows, ui.row(row, children))
  end

  local total = (snapshot.counts and snapshot.counts.agenda) or #items
  panel.render(ui.column({ padding = 12, gap = 8, flexGrow = 1 }, {
    ui.row({ align = "center" }, {
      ui.label({ text = noctalia.tr("today"), fontWeight = "bold" }),
      ui.spacer({ flexGrow = 1 }),
      ui.label({ text = tostring(total), color = "on_surface" }),
    }),
    ui.scroll({ flexGrow = 1 }, rows),
  }))
end

function complete(id)
  if pending[id] == true then
    return
  end
  pending[id] = true
  render()
  local started = noctalia.runAsync({ client.command(), "--json", "done", id }, function(result)
    pending[id] = nil
    local value = nil
    if type(result.stdout) == "string" and result.stdout ~= "" then
      value = noctalia.json.decode(result.stdout)
    end
    if result.exitCode ~= 0 or type(value) ~= "table" or value.error ~= nil then
      local message = noctalia.tr("failed")
      if type(value) == "table" and type(value.error) == "table" then
        message = value.error.message or message
      elseif type(result.stderr) == "string" and result.stderr ~= "" then
        message = noctalia.string.trim(result.stderr)
      end
      noctalia.notifyError(noctalia.tr("done_failed"), message)
      render()
      return
    end
    if snapshot ~= nil and snapshot.agenda ~= nil then
      local kept = {}
      for _, item in ipairs(snapshot.agenda) do
        if tostring(item.id) ~= id then
          table.insert(kept, item)
        end
      end
      snapshot.agenda = kept
      if snapshot.counts ~= nil then
        snapshot.counts.agenda = #kept
      end
    end
    render()
  end)
  if not started then
    pending[id] = nil
    noctalia.notifyError(noctalia.tr("done_failed"), noctalia.tr("not_started"))
    render()
  end
end

noctalia.state.watch("snapshot", function(value)
  snapshot = value
  render()
end)

function onOpen()
  open = true
  snapshot = noctalia.state.get("snapshot")
  render()
end

function onClose()
  open = false
end
