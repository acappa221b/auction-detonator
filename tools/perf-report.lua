-- The performance report (17/11/2026): one HTML page from what the performance tools wrote.
--   luajit tools/perf-report.lua <folder> [<SavedVariables\AuctionDetonator.lua>]
-- <folder> (perf-out\ by default) may have:
--   bench-machine.json, bench-this-*.json, bench-weak-*.json   tools/perf-weak.ps1 (the load test)
--   samples.csv                                              tools/perf-sample.ps1 (CPU, memory, GPU)
-- The SavedVariables file: the game's log of /adeto perf on (AUCTIONDETONATOR_PERF). Only that table
-- is read; the file is run with nothing to reach (data only).
-- The page: <folder>\report.html.
local folder = (arg[1] or "perf-out"):gsub("[/\\]$", "")
local savedPath = arg[2]

-- The game's Lua is an interpreter like LuaJIT -joff, but slower: LuaJIT's own measurements put its
-- interpreter at about 2 to 4 times the speed of Lua 5.1's. 3 is our estimate until /adeto perf in
-- the game gives the real number (the page shows the real one next to it when it has it).
local GAME_LUA_FACTOR = 3

---------------------------------------------------------------- reading

local function ReadFile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

-- A small JSON reader: enough for our own files.
local function DecodeJson(text)
  local pos = 1
  local function Skip() pos = text:find("[^%s]", pos) or #text + 1 end
  local Value
  local function String()
    local out = {}
    pos = pos + 1
    while true do
      local c = text:sub(pos, pos)
      if c == "\"" then pos = pos + 1 break end
      if c == "\\" then
        local n = text:sub(pos + 1, pos + 1)
        if n == "u" then
          local code = tonumber(text:sub(pos + 2, pos + 5), 16)
          out[#out + 1] = code < 128 and string.char(code) or "?"
          pos = pos + 6
        else
          out[#out + 1] = ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[n] or n
          pos = pos + 2
        end
      else
        out[#out + 1] = c
        pos = pos + 1
      end
    end
    return table.concat(out)
  end
  function Value()
    Skip()
    local c = text:sub(pos, pos)
    if c == "{" then
      local obj = {}
      pos = pos + 1
      Skip()
      if text:sub(pos, pos) == "}" then pos = pos + 1 return obj end
      while true do
        Skip()
        local key = String()
        Skip()
        pos = pos + 1 -- :
        obj[key] = Value()
        Skip()
        local d = text:sub(pos, pos)
        pos = pos + 1
        if d == "}" then return obj end
      end
    elseif c == "[" then
      local arr = {}
      pos = pos + 1
      Skip()
      if text:sub(pos, pos) == "]" then pos = pos + 1 return arr end
      while true do
        arr[#arr + 1] = Value()
        Skip()
        local d = text:sub(pos, pos)
        pos = pos + 1
        if d == "]" then return arr end
      end
    elseif c == "\"" then
      return String()
    elseif text:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
    elseif text:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
    elseif text:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil
    end
    local number = text:match("^-?[%d%.eE+-]+", pos)
    pos = pos + #number
    return tonumber(number)
  end
  text = text:gsub("^\239\187\191", "") -- PowerShell writes a BOM
  return Value()
end

local function ReadJson(path)
  local text = ReadFile(path)
  return text and DecodeJson(text) or nil
end

local function Median(list)
  if #list == 0 then return nil end
  table.sort(list)
  local mid = math.floor((#list + 1) / 2)
  return #list % 2 == 1 and list[mid] or (list[mid] + list[mid + 1]) / 2
end

local function Benches(kind)
  local list = {}
  for i = 1, 20 do
    local bench = ReadJson(string.format("%s/bench-%s-%d.json", folder, kind, i))
    if not bench then break end
    list[#list + 1] = bench
  end
  return list
end

local machine = ReadJson(folder .. "/bench-machine.json")
local this, weak = Benches("this"), Benches("weak")

local perf
if savedPath then
  local chunk = assert(loadfile(savedPath))
  local env = {}
  setfenv(chunk, env)
  chunk()
  perf = env.AUCTIONDETONATOR_PERF
end

local samples = {}
do
  local text = ReadFile(folder .. "/samples.csv")
  for line in (text or ""):gmatch("[^\r\n]+") do
    local t, group, n, core, pc, working, private, gpu, gpuMB = line:match("^([%d%.]+),(%a+),(%d+),([%d%.]+),([%d%.]+),([%d%.]+),([%d%.]+),([%d%.]+),([%d%.]+)$")
    if t then
      samples[#samples + 1] = { t = tonumber(t), group = group, core = tonumber(core), working = tonumber(working),
        private = tonumber(private), gpu = tonumber(gpu), gpuMB = tonumber(gpuMB) }
    end
  end
end

---------------------------------------------------------------- the page

local html = {}
local function W(...) html[#html + 1] = table.concat({ ... }) end
local function Esc(s) return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end
local function Fmt(v, digits) return v and string.format("%." .. (digits or 1) .. "f", v) or "–" end

W([[<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Auction Detonator performance</title><style>
:root{--bg:#f7f7f5;--fg:#1d1d1b;--muted:#5d5d58;--line:#d8d8d2;--card:#fff;--a:#c2410c;--b:#1d4ed8;--c:#047857;--d:#7c3aed}
@media (prefers-color-scheme:dark){:root{--bg:#141413;--fg:#ecebe6;--muted:#a3a29b;--line:#34342f;--card:#1d1d1b;--a:#fb923c;--b:#60a5fa;--c:#34d399;--d:#c4b5fd}}
body{background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,sans-serif;margin:0;padding:24px 16px}
main{max-width:1100px;margin:0 auto}h1{font-size:24px;margin:0 0 4px}h2{font-size:18px;margin:32px 0 8px}
p,li{color:var(--muted)}table{border-collapse:collapse;width:100%;background:var(--card);font-variant-numeric:tabular-nums}
th,td{border-bottom:1px solid var(--line);padding:6px 8px;text-align:right}th:first-child,td:first-child{text-align:left}
th{font-weight:600;color:var(--muted);font-size:13px}.bad{color:#b91c1c;font-weight:600}@media (prefers-color-scheme:dark){.bad{color:#f87171}}
.wrap{overflow-x:auto}svg{width:100%;height:auto;background:var(--card);border:1px solid var(--line)}
.legend span{display:inline-block;margin-right:16px;font-size:13px}.legend i{display:inline-block;width:12px;height:3px;margin-right:6px;vertical-align:middle}
</style></head><body><main><h1>Auction Detonator performance</h1>]])
W("<p>Made ", os.date("%Y-%m-%d %H:%M"), ". Times in milliseconds (ms). One frame at 60 fps is 16.7 ms: a moment over 16.7 ms is a visible hitch, over 100 ms a freeze.</p>")

-- The load test.
if #this > 0 then
  local ratio = machine and machine.thisScore and machine.weakScore and machine.thisScore / machine.weakScore or nil
  W("<h2>Load test (", Esc(this[1].data), ")</h2>")
  W("<p>The addon in the fake client, Lua without JIT (", Esc(this[1].lua), "), ", #this, " runs on this PC")
  if machine then
    W(" (", Esc(machine.cpu), ") and ", #weak, " with the CPU held to ", Fmt(machine.share * 100, 0),
      "% of one core (the weak PC, single-thread score ", Esc(machine.weakScore), " against ", Esc(machine.thisScore), ")")
  end
  W(". The medians. <b>Weak PC, in the game</b>: this PC × ", Fmt(ratio, 2), " (the weak CPU) × ", GAME_LUA_FACTOR,
    " (the game's Lua is slower than LuaJIT's interpreter: an estimate). Garbage: memory the step leaves for the collector (it cleans it later, in small pieces).</p>")
  W("<div class=wrap><table><tr><th>Moment</th><th>This PC</th><th>Weak PC, capped</th><th>Weak PC, in the game (estimate)</th><th>Longest frame, weak PC in the game (estimate)</th><th>Per frame / per item</th><th>Garbage MB</th><th>Addon memory MB</th></tr>")
  for i, step in ipairs(this[1].steps) do
    local mine, capped, longest = {}, {}, {}
    for _, b in ipairs(this) do
      mine[#mine + 1] = b.steps[i] and b.steps[i].ms or nil
      longest[#longest + 1] = b.steps[i] and b.steps[i].longestMs or nil
    end
    local long = Median(longest)
    long = long and long > 0 and ratio and long * ratio * GAME_LUA_FACTOR or nil
    for _, b in ipairs(weak) do capped[#capped + 1] = b.steps[i] and b.steps[i].ms or nil end
    local m = Median(mine)
    local game = ratio and m and m * ratio * GAME_LUA_FACTOR or nil
    local per = step.frames and game and game / step.frames or nil
    local cls = (game and not step.frames and game > 100) and " class=bad" or ""
    W("<tr><td>", Esc(step.name), "</td><td>", Fmt(m), "</td><td>", Fmt(Median(capped)), "</td><td", cls, ">", Fmt(game), "</td><td",
      (long and long > 100) and " class=bad" or "", ">", Fmt(long), "</td><td>",
      per and Fmt(per, 3) or "", "</td><td>", step.garbageKB and Fmt(step.garbageKB / 1024) or "", "</td><td>", Fmt((step.heapKB or 0) / 1024), "</td></tr>")
  end
  W("</table></div>")
  if this[1].handlers then
    W("<h3 style='font-size:15px;margin:18px 0 6px'>Our handlers, longest single run (load test, this PC)</h3>")
    W("<div class=wrap><table><tr><th>Handler</th><th>Times</th><th>Total ms</th><th>Longest ms</th><th>Longest, weak PC in the game (estimate)</th></tr>")
    for k = 1, math.min(12, #this[1].handlers) do
      local h = this[1].handlers[k]
      local est = ratio and h.max * ratio * GAME_LUA_FACTOR or nil
      W("<tr><td>", Esc(h.name), "</td><td>", h.n, "</td><td>", Fmt(h.ms), "</td><td>", Fmt(h.max), "</td><td", (est and est > 100) and " class=bad" or "", ">", Fmt(est), "</td></tr>")
    end
    W("</table></div>")
  end
  W("<p>Saved data read at login: ", this[1].savedBytes and Fmt(this[1].savedBytes / 1048576) .. " MB (+ " .. Fmt((this[1].dataBytes or 0) / 1048576) .. " MB of the Companion's data addon)" or "made up",
    ". Saved at logout (our writer, the game's is faster): ", Fmt(this[1].saveBytes / 1048576), " MB.</p>")
end

-- A line chart: series = { { label, color, points = { {x, y} } } }, marks = { {x, label} }.
local function Chart(title, series, marks, unit)
  local x0, x1, y1 = math.huge, -math.huge, 0
  for _, s in ipairs(series) do
    for _, p in ipairs(s.points) do
      if p[1] < x0 then x0 = p[1] end
      if p[1] > x1 then x1 = p[1] end
      if p[2] > y1 then y1 = p[2] end
    end
  end
  if x0 == math.huge then return end
  if x1 == x0 then x1 = x0 + 1 end
  y1 = y1 > 0 and y1 * 1.1 or 1
  local Wd, H, L, B = 1000, 260, 48, 24
  local function X(x) return L + (x - x0) / (x1 - x0) * (Wd - L - 8) end
  local function Y(y) return H - B - y / y1 * (H - B - 10) end
  W("<h3 style='font-size:15px;margin:18px 0 6px'>", Esc(title), "</h3><div class=legend>")
  for _, s in ipairs(series) do W("<span><i style='background:", s.color, "'></i>", Esc(s.label), "</span>") end
  W("</div><svg viewBox='0 0 ", Wd, " ", H, "' role=img aria-label='", Esc(title), "'>")
  for k = 0, 4 do
    local y = y1 * k / 4
    W("<line x1=", L, " x2=", Wd - 8, " y1=", Fmt(Y(y)), " y2=", Fmt(Y(y)), " stroke='var(--line)'/>",
      "<text x=", L - 6, " y=", Fmt(Y(y) + 4), " font-size=11 text-anchor=end fill='var(--muted)'>", Fmt(y, y1 < 10 and 1 or 0), "</text>")
  end
  W("<text x=", L, " y=", H - 6, " font-size=11 fill='var(--muted)'>", Esc(unit), " · ", os.date("%H:%M:%S", math.floor(x0)), " to ", os.date("%H:%M:%S", math.floor(x1)), "</text>")
  for _, m in ipairs(marks or {}) do
    if m[1] >= x0 and m[1] <= x1 then
      W("<line x1=", Fmt(X(m[1])), " x2=", Fmt(X(m[1])), " y1=10 y2=", H - B, " stroke='var(--muted)' stroke-dasharray='3 3'/>",
        "<text x=", Fmt(X(m[1]) + 3), " y=20 font-size=10 fill='var(--muted)' transform='rotate(90 ", Fmt(X(m[1]) + 3), " 20)'>", Esc(m[2]), "</text>")
    end
  end
  for _, s in ipairs(series) do
    local d = {}
    for _, p in ipairs(s.points) do d[#d + 1] = Fmt(X(p[1])) .. "," .. Fmt(Y(p[2])) end
    if #d > 0 then W("<polyline fill=none stroke='", s.color, "' stroke-width=1.5 points='", table.concat(d, " "), "'/>") end
  end
  W("</svg>")
end

local marks = {}
for _, m in ipairs(perf and perf.marks or {}) do marks[#marks + 1] = { m.t, m.name } end

-- The game's own log.
if perf then
  W("<h2>In the game (/adeto perf)</h2>")
  local loads = perf.loads or {}
  if #loads > 0 then
    local ms = {}
    for _, l in ipairs(loads) do ms[#ms + 1] = l.ms end
    W("<p>Load (our files and our saved data, at the loading screen): median ", Fmt(Median(ms), 0), " ms over ", #loads, " logins. ")
    local last = loads[#loads]
    W("Memory after the load: ", Fmt((last.memKB or 0) / 1024), " MB.</p>")
  end
  local f = perf.frames or {}
  W("<p>Frames: ", f.all or 0, ". Slow (over 50 ms): ", f.slow or 0, ". Slow with over 8 ms of our code in them: <b>", f.ours or 0, "</b>.</p>")
  local rows = {}
  for name, row in pairs(perf.events or {}) do rows[#rows + 1] = { name = name, n = row.n, ms = row.ms, max = row.max } end
  table.sort(rows, function(a, b) return a.ms > b.ms end)
  W("<div class=wrap><table><tr><th>Our handler</th><th>Times</th><th>Total ms</th><th>Average ms</th><th>Longest ms</th></tr>")
  for i = 1, math.min(25, #rows) do
    local r = rows[i]
    W("<tr><td>", Esc(r.name), "</td><td>", r.n, "</td><td>", Fmt(r.ms), "</td><td>", Fmt(r.ms / math.max(1, r.n), 2), "</td><td",
      r.max > 100 and " class=bad" or "", ">", Fmt(r.max), "</td></tr>")
  end
  W("</table></div>")
  local fps, ours, addon, all, mem = {}, {}, {}, {}, {}
  for _, s in ipairs(perf.samples or {}) do
    if s.fps then fps[#fps + 1] = { s.t, s.fps } end
    ours[#ours + 1] = { s.t, s.ourMs or 0 }
    if s.addonMs then addon[#addon + 1] = { s.t, s.addonMs } end
    if s.uiMs then all[#all + 1] = { s.t, s.uiMs } end
    if s.memKB then mem[#mem + 1] = { s.t, s.memKB / 1024 } end
  end
  Chart("Frames per second", { { label = "fps", color = "var(--b)", points = fps } }, marks, "fps")
  Chart("Our code", { { label = "our handlers, ms per second", color = "var(--a)", points = ours },
    { label = "this addon, ms per frame (game profiler)", color = "var(--c)", points = addon },
    { label = "all addons, ms per frame (game profiler)", color = "var(--d)", points = all } }, marks, "ms")
  Chart("Addon memory", { { label = "MB", color = "var(--c)", points = mem } }, marks, "MB")
end

-- The processes.
if #samples > 0 then
  W("<h2>Game and Companion (tools/perf-sample.ps1)</h2><p>CPU in % of one core (100 = one core busy), memory in MB, GPU in % of the busiest engine (as the Task Manager shows).</p>")
  local function Series(group, field)
    local out = {}
    for _, s in ipairs(samples) do if s.group == group then out[#out + 1] = { s.t, s[field] } end end
    return out
  end
  W("<div class=wrap><table><tr><th>Process</th><th>CPU % median</th><th>CPU % top</th><th>Memory MB median (working set)</th><th>Private MB median</th><th>GPU % median</th><th>GPU memory MB</th></tr>")
  for _, group in ipairs({ "game", "companion" }) do
    local core, working, private, gpu, gpuMB = {}, {}, {}, {}, {}
    local top = 0
    for _, s in ipairs(samples) do
      if s.group == group then
        core[#core + 1] = s.core
        working[#working + 1] = s.working
        private[#private + 1] = s.private
        gpu[#gpu + 1] = s.gpu
        gpuMB[#gpuMB + 1] = s.gpuMB
        if s.core > top then top = s.core end
      end
    end
    if #core > 0 then
      W("<tr><td>", group, "</td><td>", Fmt(Median(core)), "</td><td>", Fmt(top), "</td><td>", Fmt(Median(working), 0), "</td><td>", Fmt(Median(private), 0), "</td><td>", Fmt(Median(gpu)),
        "</td><td>", Fmt(Median(gpuMB), 0), "</td></tr>")
    end
  end
  W("</table></div>")
  Chart("CPU (% of one core)", { { label = "game", color = "var(--b)", points = Series("game", "core") },
    { label = "Companion", color = "var(--a)", points = Series("companion", "core") } }, marks, "%")
  Chart("Memory (MB)", { { label = "game", color = "var(--b)", points = Series("game", "working") },
    { label = "Companion", color = "var(--a)", points = Series("companion", "working") } }, marks, "MB")
  Chart("GPU (%)", { { label = "game", color = "var(--b)", points = Series("game", "gpu") },
    { label = "Companion", color = "var(--a)", points = Series("companion", "gpu") } }, marks, "%")
end

if #this == 0 and not perf and #samples == 0 then
  W("<p>Nothing to show: run tools/perf-weak.ps1, tools/perf-sample.ps1 or /adeto perf on first.</p>")
end
W("</main></body></html>")

local out = folder .. "/report.html"
local f = assert(io.open(out, "wb"))
f:write(table.concat(html, "\n"))
f:close()
print("Done: " .. out)
