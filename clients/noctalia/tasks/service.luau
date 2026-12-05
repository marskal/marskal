local client = require("./lib/client.luau")

local database = nil
local seen = nil
local healthy = false
local lastSync = 0
local busy = false
local primed = false

local function publish(snapshot)
  noctalia.state.set("snapshot", snapshot)
end

local function minutes()
  local n = noctalia.getConfig("sync_minutes")
  if type(n) ~= "number" or n < 1 then
    return 5
  end
  return n
end

local function remember(snapshot)
  healthy = snapshot.ok == true
  if type(snapshot.database) == "string" then
    database = snapshot.database
    seen = client.stamp(database)
  end
end

local function readOffline(after)
  if busy then
    return
  end
  busy = true
  local started = noctalia.runAsync({ client.command(), "--offline", "--json", "agenda" }, function(result)
    busy = false
    local snapshot = client.snapshot(result)
    remember(snapshot)
    publish(snapshot)
    if after ~= nil then
      after()
    end
  end)
  if not started then
    busy = false
    publish({ ok = false, message = noctalia.tr("not_started") })
  end
end

local function sync()
  if busy or noctalia.getSetting("shell.offline_mode") == true then
    return
  end
  busy = true
  lastSync = noctalia.nowMs()
  local started = noctalia.runAsync({ client.command(), "sync" }, function(_result)
    busy = false
    readOffline()
  end)
  if not started then
    busy = false
  end
end

function update()
  noctalia.setUpdateInterval(15000)
  if not primed then
    primed = true
    -- Show the local agenda at once, then sync so the browser's edits arrive.
    readOffline(sync)
    return
  end
  if noctalia.nowMs() - lastSync >= minutes() * 60000 then
    sync()
    return
  end
  -- A failed read has no database stamp to watch, so try again next tick.
  if not healthy or database == nil or client.stamp(database) ~= seen then
    readOffline()
  end
end

function onConfigChanged()
  database = nil
  seen = nil
  healthy = false
  primed = false
  update()
end

function onResume()
  lastSync = 0
  primed = false
  update()
end

update()
