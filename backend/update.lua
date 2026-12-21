-- Looks for a newer release on GitHub and writes it over the plugin's own folder, to run from the next start of Steam.
local fs = require("fs")
local json = require("json")
local files = require("files")
local log = require("log")
local net = require("net")
local state = require("state")
local zip = require("zip")

local M = {}

local NAME = "jmcartridges"
local REPO = "panedivitasei/JMcartridges"
local LATEST = "https://api.github.com/repos/" .. REPO .. "/releases/latest"
local DOWNLOADS = "https://github.com/" .. REPO .. "/releases/download/"

-- The most a release may unpack to.
M.MAX_BYTES = 16 * 1024 * 1024
-- Every other call to the backend waits behind the check, so it gives up sooner than a download does.
M.TIMEOUT = 6

local running = "0.0.0"
-- The newest release seen since Steam started, and its zip.
local latest, link
-- The release written to disk since Steam started.
local installed
local failed = false

function M.set_build(version)
  running = tostring(version)
end

local function numbers(version)
  local a, b, c = tostring(version):match("^(%d+)%.(%d+)%.(%d+)$")
  if not a then return nil end
  return { tonumber(a), tonumber(b), tonumber(c) }
end

-- True when version `a` comes after version `b`, which only versions of three numbers can.
function M.newer(a, b)
  local x, y = numbers(a), numbers(b)
  if not x or not y then return false end
  for i = 1, 3 do
    if x[i] ~= y[i] then return x[i] > y[i] end
  end
  return false
end

-- What the window shows: "available" has a release to install, "ready" has one waiting for Steam to restart.
function M.state()
  local prefs = state.prefs()
  local now = "none"
  if installed then
    now = "ready"
  elseif latest and M.newer(latest, running) then
    now = "available"
  end
  return { current = running, latest = latest, state = now, auto = prefs.check_updates and prefs.auto_update, failed = failed }
end

-- Asks GitHub for the newest release, unless the user switched that off.
function M.check()
  if not state.prefs().check_updates then return M.state() end
  local data = net.decode(net.get("update", LATEST, { ["User-Agent"] = NAME, ["Accept"] = "application/vnd.github+json" }, M.TIMEOUT))
  local tag = type(data) == "table" and type(data.tag_name) == "string" and data.tag_name:gsub("^v", "") or nil
  if tag and numbers(tag) then
    local want = NAME .. "-" .. tag .. ".zip"
    for _, asset in ipairs(type(data.assets) == "table" and data.assets or {}) do
      local url = type(asset) == "table" and asset.name == want and asset.browser_download_url
      if type(url) == "string" and url:sub(1, #DOWNLOADS) == DOWNLOADS then latest, link = tag, url end
    end
  end
  if latest and M.newer(latest, running) and not installed then log.line("update", running .. " runs, " .. latest .. " is out") end
  return M.state()
end

-- The plugin folder this file was loaded from, or nil.
local function root()
  local here = tostring(debug.getinfo(1, "S").source):gsub("^@", ""):gsub("\\", "/")
  return here:match("^(.+)/backend/update%.lua$")
end

local function is_dir(path)
  local ok, yes = pcall(fs.is_directory, path)
  return ok and yes == true
end

-- A release as the installer or the zip left it; a git checkout or a working copy is never written over.
local function updatable(dir)
  if not dir or not files.is_file(dir .. "/plugin.json") or not files.is_file(dir .. "/backend/main.lua") then return false end
  return not (is_dir(dir .. "/.git") or files.is_file(dir .. "/.git") or files.is_file(dir .. "/package.json"))
end

-- A path that stays inside the plugin folder.
local function plain(rel)
  return rel:match("^[%w%._%-/]+$") ~= nil and not rel:find("..", 1, true) and not rel:find("//", 1, true) and rel:sub(1, 1) ~= "/" and rel:sub(-1) ~= "/"
end

local function put(path, body)
  local f = io.open(path, "wb")
  if not f then return false end
  local written = f:write(body)
  local closed = f:close()
  return written and closed and files.size(path) == #body
end

local NEW, OLD = ".jm-new", ".jm-old"

-- Every file is written beside its target first, then each takes its target's place; a failure puts the old files back.
local function swap(list)
  for _, file in ipairs(list) do
    local dir = file.path:match("^(.+)/[^/]+$")
    pcall(function()
      if not fs.is_directory(dir) then fs.create_directories(dir) end
    end)
    if not put(file.path .. NEW, file.body) then
      for _, staged in ipairs(list) do os.remove(staged.path .. NEW) end
      return false
    end
  end
  local done, ok = {}, true
  for _, file in ipairs(list) do
    os.remove(file.path .. OLD)
    local had = files.size(file.path) ~= nil
    if had and not os.rename(file.path, file.path .. OLD) then
      ok = false
      break
    end
    if not os.rename(file.path .. NEW, file.path) then
      if had then os.rename(file.path .. OLD, file.path) end
      ok = false
      break
    end
    done[#done + 1] = { path = file.path, had = had }
  end
  if not ok then
    for i = #done, 1, -1 do
      os.remove(done[i].path)
      if done[i].had then os.rename(done[i].path .. OLD, done[i].path) end
    end
    for _, staged in ipairs(list) do os.remove(staged.path .. NEW) end
    return false
  end
  for _, file in ipairs(done) do os.remove(file.path .. OLD) end
  return true
end

-- Nil when the release is in place, else why it is not.
local function install()
  local dir = root()
  if not updatable(dir) then return "this copy is not an installed release" end
  local res, err = net.binary("update", link)
  if type(res) ~= "table" or res.status ~= 200 or type(res.body) ~= "string" then
    return "the download failed: " .. tostring(err or (type(res) == "table" and res.status))
  end
  local entries = zip.read(res.body, M.MAX_BYTES)
  if not entries then return "the zip could not be read" end
  local list, bodies = {}, {}
  for _, entry in ipairs(entries) do
    local rel = entry.name:match("^" .. NAME .. "/(.+)$")
    if not rel or not plain(rel) then return "the zip holds an unexpected file: " .. entry.name:sub(1, 80) end
    bodies[rel] = entry.body
    -- The manifest goes last, so its version is only on disk once the rest is.
    if rel ~= "plugin.json" then list[#list + 1] = { path = dir .. "/" .. rel, body = entry.body } end
  end
  local ok, manifest = pcall(json.decode, bodies["plugin.json"] or "")
  if not (ok and type(manifest) == "table" and manifest.name == NAME and manifest.version == latest) then return "the zip is not release " .. latest end
  if not (bodies["backend/main.lua"] and bodies[".millennium/Dist/index.js"]) then return "the zip is not a whole plugin" end
  list[#list + 1] = { path = dir .. "/plugin.json", body = bodies["plugin.json"] }
  -- Modules that load on first use are loaded now, so this run of Steam never mixes two builds.
  for _, entry in ipairs(files.list(dir .. "/backend")) do
    local name = type(entry) == "table" and type(entry.name) == "string" and entry.name:match("^([%w_]+)%.lua$")
    if name and name ~= "main" then pcall(require, name) end
  end
  if not swap(list) then return "the files could not be written" end
  return nil, #list
end

-- Installs the release the last check found.
function M.install()
  failed = false
  if not (latest and link and M.newer(latest, installed or running)) then return M.state() end
  local ok, why, count = pcall(install)
  if ok and not why then
    installed = latest
    log.line("update", string.format("%s is installed over %s (%d files) and runs once Steam restarts", latest, running, count))
  else
    failed = true
    log.line("update", latest .. " was not installed: " .. tostring(why))
  end
  return M.state()
end

return M
