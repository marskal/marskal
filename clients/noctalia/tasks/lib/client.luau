-- Talks to the marskal binary. Each entry gets its own copy of this module.

local M = {}

function M.command()
  local cmd = noctalia.getConfig("command")
  if type(cmd) ~= "string" or cmd == "" then
    return "marskal"
  end
  return cmd
end

-- One snapshot the service publishes and the widget and panel draw.
-- ok is false when marskal could not be read; the agenda is then absent.
function M.snapshot(result)
  local value = nil
  if type(result.stdout) == "string" and result.stdout ~= "" then
    value = noctalia.json.decode(result.stdout)
  end

  local failed = result.exitCode ~= 0 or type(value) ~= "table" or value.error ~= nil
  if failed then
    local message = noctalia.tr("failed")
    if type(value) == "table" and type(value.error) == "table" and type(value.error.message) == "string" then
      message = value.error.message
    elseif type(result.stderr) == "string" and result.stderr ~= "" then
      message = noctalia.string.trim(result.stderr)
    end
    return { ok = false, message = message }
  end

  return {
    ok = true,
    agenda = value.agenda or {},
    counts = value.counts or {},
    database = value.database,
  }
end

function M.when(item)
  if type(item.at_unix) ~= "number" then
    return ""
  end
  local clock = noctalia.formatTime(noctalia.timeFormat(), item.at_unix)
  local day = noctalia.formatTime("%Y-%m-%d", item.at_unix)
  local today = noctalia.formatTime("%Y-%m-%d")
  local text = (day == today) and clock or (day .. " " .. clock)
  if item.due == true then
    return noctalia.tr("due_at", { when = text })
  end
  return text
end

function M.overdue(item)
  return item.due == true and type(item.at_unix) == "number" and item.at_unix * 1000 <= noctalia.nowMs()
end

-- The newer of the database and its WAL. SQLite commits land in the WAL
-- first, so the database file's own time stays put until a checkpoint.
function M.stamp(path)
  if type(path) ~= "string" or path == "" then
    return nil
  end
  local db = noctalia.fileInfo(path)
  local wal = noctalia.fileInfo(path .. "-wal")
  local dbMtime = db and db.mtime or nil
  local walMtime = wal and wal.mtime or nil
  if dbMtime == nil then
    return walMtime
  end
  if walMtime == nil or walMtime < dbMtime then
    return dbMtime
  end
  return walMtime
end

return M
