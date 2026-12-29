-- Unit tests for Scripts/main.lua outside the game: the bootstrap, settings, and the glue between time.lua and core's
-- UI helpers (clock stories 1 and 3), against a fake core (client.connect, core.ui.text, core.settings, core.log,
-- core.clock), a fake sky and stubbed UE4SS globals. The in-game proof is run.ps1 (story 4).
-- Run from the repo root with any standalone Lua 5.3 or 5.4:  texlua test/unit/main_test.lua
local ROOT = (arg and arg[0] or ""):match("^(.*)[/\\]test[/\\]unit[/\\][^/\\]+$") or "."
local MAIN = ROOT .. "/Scripts/main.lua"

local passed, failed = 0, 0
local function ok(cond, name, detail)
    if cond then passed = passed + 1 else failed = failed + 1; io.stdout:write("FAIL " .. name .. (detail ~= nil and (" -- " .. tostring(detail)) or "") .. "\n") end
end
local function eq(got, want, name) ok(got == want, name, "got " .. tostring(got) .. ", want " .. tostring(want)) end

-- ---------------------------------------------------------------- fakes
local W -- the world of one test: printed lines, ui calls, loops, hooks, sky
local realLoadfile, realOpen = loadfile, io.open

local function newSky(path, tod)
    local s = { path = path, alive = true }
    s["Time of Day"] = tod
    function s:IsValid() return self.alive end
    function s:GetFullName() return "Ultra_Dynamic_Sky_C " .. self.path end
    s["Time Of Day to H/M/S"] = function(self, t, oh, om)
        local x = (t % 2400) / 100
        oh.Hour = math.floor(x)
        om.Minute = math.floor((x - math.floor(x)) * 60)
    end
    W.objects[path] = s
    return s
end
local function tod(h, m) return h * 100 + (m + 0.5) * 100 / 60 end -- mid-minute, as a live sky almost always is

local INVALID = { IsValid = function() return false end }
function FindFirstOf(cls)
    if cls == "BP_FirstPersonGameState_C" then return W.gs or INVALID end
    W.finds = W.finds + 1
    return W.sky or INVALID
end
function StaticFindObject(p) local o = W.objects[p] return (o and o.alive) and o or INVALID end
function LoopInGameThreadWithDelay(ms, fn) W.loops[#W.loops + 1] = { ms = ms, fn = fn }; return #W.loops end
function RegisterLoadMapPostHook(fn) W.loadMapHooks[#W.loadMapHooks + 1] = fn end
function LoopAsync() W.async = W.async + 1 end
function ExecuteInGameThread() W.async = W.async + 1 end
print = function(s) W.printed[#W.printed + 1] = (tostring(s):gsub("\n$", "")) end

-- core's logger shape (nucleus.log): one line per call, "[HudClock] LEVEL msg".
local function newLog(tag)
    local L = { debugEnabled = false }
    local function emit(level, fmt, ...) print("[" .. tag .. "] " .. level .. string.format(fmt, ...) .. "\n") end
    function L.info(f, ...) emit("", f, ...) end
    function L.warn(f, ...) emit("WARN ", f, ...) end
    function L.error(f, ...) emit("ERROR ", f, ...) end
    function L.debug(f, ...) if L.debugEnabled then emit("DEBUG ", f, ...) end end
    return L
end

local function newUi()
    local U = { calls = {}, els = {} }
    local function rec(...) U.calls[#U.calls + 1] = table.pack(...) end
    U.text = {
        create = function(spec)
            rec("create", spec)
            if U.failCreate then error("nucleus.ui.text.create: boom") end
            local h = setmetatable({}, { __index = { id = spec.id }, __newindex = function() error("read-only") end })
            U.els[h] = { text = spec.text, visible = true, place = spec.place }
            return h
        end,
        set = function(h, t)
            rec("set", t)
            if U.failSet then error("nucleus.ui.text.set: boom") end
            U.els[h].text = t
        end,
        setVisible = function(h, v)
            assert(type(v) == "boolean")
            rec("setVisible", v)
            U.els[h].visible = v
        end,
        isShown = function(h) return U.els[h].visible end,
    }
    return U
end

-- Loads main.lua fresh. opts: client = false (core not installed) | nil; dev = text of Scripts/dev.lua (nil: none).
local function boot(opts)
    opts = opts or {}
    W = { printed = {}, loops = {}, loadMapHooks = {}, objects = {}, finds = 0, async = 0, connects = {} }
    package.loaded["time"] = nil
    package.loaded["nucleus.client"] = nil
    package.preload["nucleus.client"] = nil
    if opts.client ~= false then
        package.preload["nucleus.client"] = function()
            return { connect = function(o) W.connects[#W.connects + 1] = o end }
        end
    end
    loadfile = function(path, ...)
        W.loadfiles = (W.loadfiles or 0) + (path:match("[/\\]dev%.lua$") and 1 or 0)
        return realLoadfile(path, ...)
    end
    io.open = function(path, mode)
        if path:match("[/\\]dev%.lua$") then
            if not opts.dev then return nil, "cannot open " .. path end
            local text = opts.dev
            return { read = function() local t = text; text = nil; return t end, close = function() end }
        end
        return realOpen(path, mode)
    end
    local chunk = assert(realLoadfile(MAIN))
    chunk()
    loadfile = realLoadfile
    io.open = realOpen
end

local function connect(core)
    local c = W.connects[1]
    c.onReady(core)
end
-- o.every: what core.settings.get("updateEvery") returns (default 1); o.getErr: get raises it; o.settings = false: no
-- core.settings at all.
local function newCore(o)
    o = o or {}
    local now = 0
    local core = { name = "Nucleus", version = "0.9.0", log = newLog("HudClock") }
    if o.ui ~= false then core.ui = newUi() end
    if o.settings ~= false then
        W.watchers = {}
        core.settings = {
            get = function(k)
                if k == "mode" then W.modeGets = (W.modeGets or 0) + 1; return o.mode == nil and "Time" or o.mode end
                W.gets = (W.gets or 0) + 1
                if o.getErr then error(o.getErr, 0) end
                assert(k == "updateEvery", "unexpected key " .. tostring(k))
                if o.every == nil then return 1 end
                return o.every
            end,
            watch = function(fn) W.watchers[#W.watchers + 1] = fn return #W.watchers end,
        }
    end
    if o.clock ~= false then core.clock = { micros = o.micros or function() now = now + 25 return now end } end
    return core
end
local function tick(n) for _ = 1, (n or 1) do W.loops[1].fn() end end
local function lines(pat) local r = {} for _, l in ipairs(W.printed) do if l:find(pat) then r[#r + 1] = l end end return r end
local function callsSince(U, i, name) local r = {} for k = i + 1, #U.calls do if U.calls[k][1] == name then r[#r + 1] = U.calls[k][2] end end return r end

-- ---------------------------------------------------------------- bootstrap (story 1)
do -- Core not installed: exactly one [HudClock] line, the bootstrap's own; nothing else happens.
    boot{ client = false }
    eq(#W.printed, 1, "no core: exactly one line")
    eq(W.printed[1], "[HudClock] Nucleus is not installed. HudClock will not run.", "no core: the line names the cause")
    eq(#W.connects, 0, "no core: no connect")
    eq(#W.loops, 0, "no core: no loop")
end

do -- Core installed: connect{ mod = "HudClock", need = ">=0.58.0" }, and nothing logged before it answers.
    boot()
    eq(#W.connects, 1, "connect called once")
    local c = W.connects[1]
    ok(c.mod == "HudClock" and c.need == ">=0.58.0", "connect{ mod = 'HudClock', need = '>=0.58.0' } (style.shadow)", tostring(c.mod) .. " " .. tostring(c.need))
    ok(type(c.onReady) == "function" and type(c.onFail) == "function", "connect gets onReady and onFail")
    eq(#W.printed, 0, "nothing printed during main.lua")
    -- onFail: connect has already logged its one line; the clock adds nothing (CAP-3).
    c.onFail("Nucleus 0.1.0 is older than HudClock needs (>=0.9.0). Update Nucleus.")
    eq(#W.printed, 0, "onFail adds no line")
    eq(#W.loops, 0, "onFail starts nothing")
end

do -- updateEvery from core.settings, read in onReady; a problem is one WARN after connect and N = 1.
    boot()
    eq(#W.printed, 0, "nothing before connect")
    connect(newCore{ every = 7 })
    eq(W.gets, 1, "core.settings.get('updateEvery') once in onReady")
    eq(#lines("^%[HudClock%] READY updateEvery=7 element=clock%.time$"), 1, "READY shows the stored value")
    eq(#lines("WARN"), 0, "no WARN")
    eq(#W.watchers, 1, "one settings watcher")
    boot()
    connect(newCore{ getErr = "nucleus.settings.get: call-failed channel class not loaded" })
    eq(#lines("^%[HudClock%] WARN updateEvery could not be read from Nucleus's settings %(nucleus%.settings%.get: call%-failed"), 1, "get raises: one WARN")
    ok(#lines("^%[HudClock%] READY updateEvery=1 element=clock%.time$") == 1, "get raises: runs with updateEvery = 1")
    boot()
    connect(newCore{ settings = false })
    ok(#lines("WARN updateEvery could not be read") == 1 and #lines("WARN could not watch Nucleus's settings") == 1 and #lines("READY updateEvery=1 ") == 1,
        "no core.settings: WARNs, N = 1, still runs")
    for _, bad in ipairs({ 0, 61, 2.5, "5", false }) do
        boot()
        connect(newCore{ every = bad })
        ok(#lines("WARN updateEvery could not be read from Nucleus's settings %(got " .. tostring(bad):gsub("%.", "%%.") .. "%); using 1") == 1
            and #lines("READY updateEvery=1 ") == 1, "a bad stored value falls back to 1: " .. tostring(bad))
    end
end

do -- dev.lua: read as text, never run
    boot{ dev = "return { debug = true }" }
    eq(W.loadfiles or 0, 0, "dev.lua is never loaded as code")
    boot{ dev = "os.exit(3) -- profile = true" }
    eq(W.loadfiles or 0, 0, "dev.lua with code in it: still only text")
end

do -- No UI helpers on the api: one ERROR line, no element, no loop.
    boot()
    connect(newCore{ ui = false })
    eq(#lines("^%[HudClock%] ERROR Nucleus's UI helpers are not available%. HudClock will not run%.$"), 1, "no core.ui: one ERROR line")
    eq(#W.loops, 0, "no core.ui: no loop")
end

do -- create fails: one ERROR line, no loop.
    boot()
    local core = newCore()
    core.ui.failCreate = true
    connect(core)
    eq(#lines("ERROR could not create the clock element"), 1, "create fails: one ERROR line")
    eq(#W.loops, 0, "create fails: no loop")
end

-- ---------------------------------------------------------------- the glue (story 3)
do
    boot()
    local core = newCore()
    local U = core.ui
    connect(core)
    -- Created once, hidden, top-right, id clock.time, then READY and one 250 ms game-thread loop.
    eq(#U.calls >= 2 and U.calls[1][1], "create", "first ui call is create")
    local spec = U.calls[1][2]
    ok(spec.id == "clock.time" and spec.text == "" and spec.place.host == "hud" and spec.place.corner == "top-right"
        and spec.place.absolute == nil and spec.place.offset == nil, "create{ id = 'clock.time', text = '', place = { host = 'hud', corner = 'top-right' } }")
    ok(spec.style and spec.style.shadow == true, "text alone in the corner: created with the shadow style")
    ok(U.calls[2][1] == "setVisible" and U.calls[2][2] == false, "then setVisible(el, false)")
    eq(#U.calls, 2, "nothing else before the first tick")
    eq(#W.loops, 1, "one loop")
    eq(W.loops[1].ms, 250, "the loop runs every 250 ms (clock story 5)")
    eq(W.async, 0, "never LoopAsync or ExecuteInGameThread")
    eq(#W.loadMapHooks, 1, "one LoadMap post-hook")
    eq(#lines("^%[HudClock%] READY updateEvery=1 element=clock%.time$"), 1, "READY logged")

    -- No sky (loading): stays hidden, no text set.
    local i = #U.calls
    tick(3)
    eq(#callsSince(U, i, "set"), 0, "no sky: no set")
    local vis = callsSince(U, i, "setVisible")
    ok(#vis == 3 and vis[1] == false and vis[3] == false, "no sky: setVisible(false) each tick")
    eq(#lines("HIDDEN"), 0, "no sky from the start: no HIDDEN line")

    -- A sky appears at 10:07: text set first, then shown, on the same tick.
    W.sky = newSky("/Game/Maps/SmallLoweIsland/SmallMap.SmallMap:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(10, 7))
    i = #U.calls
    tick()
    ok(U.calls[i + 1][1] == "set" and U.calls[i + 1][2] == "10:07", "first value: set('10:07') first", U.calls[i + 1] and (U.calls[i + 1][1] .. " " .. tostring(U.calls[i + 1][2])))
    ok(U.calls[i + 2][1] == "setVisible" and U.calls[i + 2][2] == true, "first value: then setVisible(true)")
    eq(#lines("^%[HudClock%] VISIBLE 10:07 %(updateEvery=1%)$"), 1, "VISIBLE line")

    -- Same minute: no set, setVisible(true) again (core makes that a no-op).
    i = #U.calls
    tick(2)
    eq(#callsSince(U, i, "set"), 0, "same minute: no set")
    eq(#callsSince(U, i, "setVisible"), 0, "same minute: no repeated setVisible(true)")

    -- The next minute: one set.
    W.sky["Time of Day"] = tod(10, 8)
    i = #U.calls
    tick()
    local sets = callsSince(U, i, "set")
    ok(#sets == 1 and sets[1] == "10:08", "next minute: set('10:08')", sets[1])
    eq(#lines("VISIBLE"), 1, "no second VISIBLE line while shown")

    -- The sky goes away (back to loading): hidden, one HIDDEN line, last reset.
    W.sky.alive = false; W.sky = nil
    i = #U.calls
    tick()
    local v = callsSince(U, i, "setVisible")
    ok(#v == 1 and v[1] == false, "sky gone: setVisible(false)")
    eq(#lines("^%[HudClock%] HIDDEN no sky$"), 1, "sky gone: one HIDDEN line")
    tick(2)
    eq(#lines("HIDDEN"), 1, "still gone: no more HIDDEN lines")
    eq(#lines("WARN"), 0, "no sky is normal: no WARN")

    -- A new match at the same minute as before: shown immediately (last was reset), text set before showing.
    W.sky = newSky("/Game/Maps/SmallLoweIsland/SmallMap.SmallMap:PersistentLevel.Ultra_Dynamic_Sky_C_1", tod(10, 8))
    i = #U.calls
    tick()
    ok(U.calls[i + 1][1] == "set" and U.calls[i + 1][2] == "10:08" and U.calls[i + 2][1] == "setVisible" and U.calls[i + 2][2] == true,
        "new match: set then show at once, even at the same boundary")

    -- A map change runs the LoadMap hook: the sky path is forgotten, so the next read scans again.
    local f0 = W.finds
    i = #U.calls
    W.loadMapHooks[1]()
    ok(#U.calls == i + 1 and U.calls[i + 1][1] == "setVisible" and U.calls[i + 1][2] == false, "LoadMap: hides at once")
    tick()
    eq(W.finds, f0 + 1, "after LoadMap: one FindFirstOf")
    ok(U.calls[i + 2][1] == "set" and U.calls[i + 3][1] == "setVisible" and U.calls[i + 3][2] == true,
        "after LoadMap: the next tick sets the time, then shows it (no stale flash)")
    tick()
    eq(W.finds, f0 + 1, "then by path again")

    -- The conversion is checked against the sky's function once per sky: one VERIFY line per match.
    eq(#lines("^%[HudClock%] VERIFY "), 3, "one VERIFY line per sky and per map change (two skies, one LoadMap)")

    -- A read error (Time of Day gone after a patch): hidden, one WARN, however many ticks.
    W.sky["Time of Day"] = nil
    i = #U.calls
    tick(5)
    v = callsSince(U, i, "setVisible")
    ok(#v == 5 and v[1] == false, "read error: hidden")
    eq(#lines("WARN time unreadable %('Time of Day' is not a number"), 1, "read error: logged once")
    eq(#callsSince(U, i, "set"), 0, "read error: never a wrong time")
    -- It reads again: shown again.
    W.sky["Time of Day"] = tod(11, 0)
    i = #U.calls
    tick()
    sets = callsSince(U, i, "set")
    ok(#sets == 1 and sets[1] == "11:00", "recovers: shows the time again", sets[1])

    -- The sky's function disagrees with Lua's conversion on a new sky: one WARN, and its answer is shown.
    W.loadMapHooks[1]()
    W.sky["Time Of Day to H/M/S"] = function(self, t, oh, om) oh.Hour = 11; om.Minute = 2 end
    i = #U.calls
    tick()
    sets = callsSince(U, i, "set")
    ok(#sets == 1 and sets[1] == "11:02", "disagreement: the function's answer", sets[1])
    eq(#lines("WARN Lua's conversion of .* using the sky's function from now on"), 1, "disagreement: one WARN")
    W.sky["Time Of Day to H/M/S"] = function(self, t, oh, om) oh.Hour = 11; om.Minute = 0 end

    -- A tick that throws inside core (set raising): caught, one WARN, hidden, no error escapes the loop.
    U.failSet = true
    -- 11:03, ahead of the shown 11:02 (a step back of 1 or 2 is held back and would never reach set).
    W.sky["Time Of Day to H/M/S"] = function(self, t, oh, om) oh.Hour = 11; om.Minute = 3 end
    local okT = pcall(tick, 3)
    ok(okT, "a throwing tick never escapes the loop callback")
    eq(#lines("WARN tick failed: "), 1, "a throwing tick: one WARN")
    eq(U.calls[#U.calls][1] == "setVisible" and U.calls[#U.calls][2], false, "a throwing tick: hidden")
    U.failSet = false
    tick()
    eq(U.els[next(U.els)].text, "11:03", "after the throw: shows again")
end

do -- With core's weak handles: the sky is kept as a handle, re-found by Deref; freed and re-found on a map change.
    boot()
    local core = newCore()
    local handles, nextH, refs, derefs, freed = {}, 0, 0, 0, 0
    core.ref = function(o) refs = refs + 1; nextH = nextH + 1; handles[nextH] = o; return nextH end
    core.deref = function(h) derefs = derefs + 1; local o = handles[h]; return (o and o.alive) and o or nil end
    core.free = function(h) freed = freed + 1; handles[h] = nil end
    connect(core)
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(8, 0))
    local static0 = 0
    local realSFO = StaticFindObject
    StaticFindObject = function(p) static0 = static0 + 1; return realSFO(p) end
    tick(); tick(); tick()
    ok(refs == 1 and derefs == 2 and static0 == 0 and W.finds == 1, "handles: one FindFirstOf and Ref, then Deref; no StaticFindObject",
        ("refs=%d derefs=%d static=%d finds=%d"):format(refs, derefs, static0, W.finds))
    W.loadMapHooks[1]()
    ok(freed == 1, "handles: a map change frees the handle")
    W.sky.alive = false
    W.sky = newSky("/Game/Maps/Y.Y:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(9, 0))
    tick()
    ok(refs == 2 and W.finds == 2 and core.ui.els[next(core.ui.els)].text == "09:00", "handles: the new world's sky is found and shown")
    W.sky.alive = false; W.sky = nil
    tick()
    ok(freed == 2 and #lines("HIDDEN no sky") == 1, "handles: a dead sky's handle is freed and the clock hides")
    StaticFindObject = realSFO
end

do -- updateEvery = 5: multiples of 5, changes only at multiples.
    boot()
    local core = newCore{ every = 5 }
    local U = core.ui
    connect(core)
    eq(#lines("READY updateEvery=5 "), 1, "READY with updateEvery=5")
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(10, 7))
    local shown = {}
    local i = #U.calls
    for m = 7, 31 do W.sky["Time of Day"] = tod(10, m); tick() end
    for _, t in ipairs(callsSince(U, i, "set")) do shown[#shown + 1] = t end
    eq(table.concat(shown, " "), "10:05 10:10 10:15 10:20 10:25 10:30", "n=5: shows 10:05, then each multiple of 5 once")
end

do -- Clock story 5: a step back of 1 or 2 shown values is held back (a client's replication snap); 3 or more shows.
    boot()
    local core = newCore()
    local U = core.ui
    connect(core)
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(10, 8))
    tick()
    local function setsAfter(h, m)
        W.sky["Time of Day"] = tod(h, m)
        local i = #U.calls
        tick()
        return callsSince(U, i, "set")
    end
    eq(#setsAfter(10, 7), 0, "hold-back: 10:08 -> 10:07 keeps 10:08")
    eq(#setsAfter(10, 6), 0, "hold-back: 10:08 -> 10:06 keeps 10:08")
    eq(#setsAfter(10, 8), 0, "hold-back: back at 10:08, nothing to change")
    local s = setsAfter(10, 9)
    ok(#s == 1 and s[1] == "10:09", "hold-back: then forward to 10:09 as usual", s[1])
    s = setsAfter(10, 6)
    ok(#s == 1 and s[1] == "10:06", "hold-back: 3 back (10:09 -> 10:06) shows at once", s[1])
    s = setsAfter(12, 6)
    ok(#s == 1 and s[1] == "12:06", "forward jump +120 shows at once", s[1])
    s = setsAfter(23, 59)
    ok(#s == 1 and s[1] == "23:59", "a big step (12:06 -> 23:59) shows at once", s[1])
    s = setsAfter(24, 0)
    ok(#s == 1 and s[1] == "00:00", "the midnight wrap 23:59 -> 00:00 shows at once", s[1])
    eq(#setsAfter(23, 59), 0, "hold-back across midnight: 00:00 -> 23:59 keeps 00:00")
    -- After a hide (no sky) last is cleared: the next value shows at once, even one behind.
    W.sky.alive = false; W.sky = nil
    tick()
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_1", tod(23, 59))
    local i = #U.calls
    tick()
    s = callsSince(U, i, "set")
    ok(#s == 1 and s[1] == "23:59", "after a hide the next value shows at once, even one behind", s[1])
    -- And after a map change (LoadMap hook).
    W.loadMapHooks[1]()
    W.sky["Time of Day"] = tod(23, 58)
    i = #U.calls
    tick()
    s = callsSince(U, i, "set")
    ok(#s == 1 and s[1] == "23:58", "after LoadMap the next value shows at once, even one behind", s[1])
end

-- Each lobby speed, read every 0.25 s: Fast 3.0 Time of Day units a real second (0.75 a tick), Normal 2.0 (0.5),
-- Long 1.0 (0.25); a game minute is 100/60 units. Every change is +n.
for _, sp in ipairs({ { "Fast", 0.75 }, { "Normal", 0.5 }, { "Long", 0.25 } }) do
    for _, n in ipairs({ 1, 5 }) do
        boot()
        local core = newCore{ every = n }
        local U = core.ui
        connect(core)
        local t = tod(10, 0)
        W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", t)
        local i = #U.calls
        for _ = 1, 400 do t = t + sp[2]; W.sky["Time of Day"] = t; tick() end
        local shown = callsSince(U, i, "set")
        local bad = 0
        for k = 2, #shown do
            local a, b = shown[k - 1], shown[k]
            local ma = tonumber(a:sub(1, 2)) * 60 + tonumber(a:sub(4, 5))
            local mb = tonumber(b:sub(1, 2)) * 60 + tonumber(b:sub(4, 5))
            if (mb - ma) % 1440 ~= n then bad = bad + 1 end
        end
        local minutes = math.floor(400 * sp[2] * 60 / 100)
        ok(#shown >= (minutes - 1) // n and bad == 0, "n=" .. n .. " at " .. sp[1] .. ", 250 ms reads: every change is +" .. n,
            ("%d changes, %d not +%d"):format(#shown, bad, n))
    end
end

do -- A watched change applies at the next tick (changeable "anytime"): one SETTING line, the new rounding at once.
    boot()
    local core = newCore()
    local U = core.ui
    connect(core)
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(10, 7))
    tick()
    local i = #U.calls
    W.watchers[1]("other.key", 3)
    eq(#lines("SETTING"), 0, "another key: ignored")
    W.watchers[1]("updateEvery", 5)
    eq(#lines("^%[HudClock%] SETTING updateEvery=5$"), 1, "SETTING line")
    tick()
    local sets = callsSince(U, i, "set")
    ok(#sets == 1 and sets[1] == "10:05", "next tick shows the new rounding (10:07 -> 10:05)", sets[1])
    W.watchers[1]("updateEvery", 5)
    eq(#lines("SETTING"), 1, "the same value again: nothing")
    W.watchers[1]("updateEvery", 0)
    eq(#lines("WARN updateEvery changed to 0, which isn't an integer from 1 to 60; keeping 5"), 1, "a bad value: one WARN, kept")
    W.watchers[1]("updateEvery", 1)
    i = #U.calls
    tick()
    sets = callsSince(U, i, "set")
    ok(#sets == 1 and sets[1] == "10:07", "back to 1: 10:07 at the next tick", sets[1])
    eq(#lines("VISIBLE"), 1, "no new VISIBLE line while shown")
end

do -- Debug lines: SHOW per change and a TICK cost line every 240 ticks (a minute), only with debug = true.
    boot{ dev = "return { debug = true }" }
    local core = newCore()
    connect(core)
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(9, 5))
    tick(240)
    eq(#lines("^%[HudClock%] DEBUG SHOW 09:05$"), 1, "debug: one SHOW line per shown value")
    local cost = lines("^%[HudClock%] DEBUG TICK n=240 avg [%d%.]+ max %d+ us %(read [%d%.]+, set [%d%.]+ over 1 changes, log [%d%.]+%)$")
    eq(#cost, 1, "debug: one TICK cost line per 240 ticks")
    boot()
    connect(newCore())
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(9, 5))
    tick(240)
    eq(#lines("DEBUG"), 0, "no debug lines by default")
    boot{ dev = "return { profile = true }" }
    connect(newCore())
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(9, 5))
    tick(240)
    eq(#lines("^%[HudClock%] TICK n=240 avg [%d%.]+ max %d+ us %(read 0%.0, set 0%.0 over 1 changes, log 0%.0%)$"), 1, "profile: one info TICK line, whole tick only")
    eq(#lines("DEBUG"), 0, "profile: no DEBUG lines")
    boot{ dev = "return { debug = true }" }
    connect(newCore{ clock = false })
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(9, 5))
    ok(pcall(tick, 240), "no core.clock: ticks still run")
    eq(#lines("DEBUG TICK"), 0, "no core.clock: no cost line")
end

do -- The clock never keeps a UObject: after ticks, its upvalues hold no sky.
    boot()
    local core = newCore()
    connect(core)
    W.sky = newSky("/Game/Maps/X.X:PersistentLevel.Ultra_Dynamic_Sky_C_0", tod(12, 0))
    tick(2)
    local held = false
    local fn = W.loops[1].fn
    local seen = {}
    local function scan(f, depth)
        if depth > 4 or seen[f] then return end
        seen[f] = true
        for k = 1, 64 do
            local name, val = debug.getupvalue(f, k)
            if not name then break end
            if val == W.sky then held = true end
            if type(val) == "function" then scan(val, depth + 1) end
            if type(val) == "table" and val ~= W and val ~= core and val ~= core.ui and val ~= core.settings then
                for _, x in pairs(val) do if x == W.sky then held = true end end
            end
        end
    end
    scan(fn, 0)
    ok(not held, "no upvalue holds the sky object")
end

-- ---------------------------------------------------------------- daylight mode (daylight story 1)
local SKYP = "/Game/Maps/SmallLoweIsland/SmallMap.SmallMap:PersistentLevel.Ultra_Dynamic_Sky_C_0"
local function daySky(t, dawn, dusk)
    local s = newSky(SKYP, t)
    s["Dawn Time"], s["Dusk Time"] = dawn, dusk
    return s
end
local function withImage(core)
    local I = { calls = {}, els = {} }
    core.has = function(n) return n == "ui.image.file" end
    I.panels = {}
    core.ui.panel = {
        create = function(spec)
            local h = {}
            I.panels[#I.panels + 1] = { h = h, spec = spec }
            return h
        end,
        remove = function(h) I.removed = h end,
    }
    core.ui.image = {
        create = function(spec)
            I.calls[#I.calls + 1] = { "create", spec }
            local h = {}
            I.els[h] = { file = spec.image.file, visible = true, place = spec.place }
            I.h = h
            return h
        end,
        set = function(h, t) I.calls[#I.calls + 1] = { "set", t }; I.els[h].file = t.image.file end,
        setVisible = function(h, v) I.calls[#I.calls + 1] = { "setVisible", v }; I.els[h].visible = v end,
    }
    return I
end

do -- Daylight by day: moon and the time to dusk; the flip to a sun and the wrap to dawn; the icon is left of the text.
    boot()
    local core = newCore{ mode = "Daylight" }
    local I = withImage(core)
    local U = core.ui
    connect(core)
    eq(#lines("^%[HudClock%] MODE Daylight$"), 1, "daylight: MODE line")
    local c = I.calls[1][2]
    local ps = I.panels[1].spec
    ok(#I.panels == 1 and ps.id == "clock.box" and ps.layout == "horizontal" and ps.place.corner == "top-right" and ps.place.host == "hud"
        and ps.style.background == "none" and ps.style.padding == "none", "panel: one horizontal box in the top-right corner, no background or padding")
    ok(c.id == "clock.icon" and c.place.panel == I.panels[1].h and c.image.file == "Icons/clock.png", "icon: created first in the panel")
    local tspec = U.calls[1][2]
    ok(tspec.id == "clock.time" and tspec.place.panel == I.panels[1].h and tspec.place.corner == nil, "text: created in the panel, after the icon")
    ok(I.calls[2][1] == "setVisible" and I.calls[2][2] == false, "icon: created hidden")
    ok(c.style and c.style.shadow == true, "icon: created with the shadow style")
    ok(tspec.style and tspec.style.shadow == true, "text in the panel: created with the shadow style")
    W.sky = daySky(1500, 600, 1800)
    tick()
    local textH = next(U.els)
    eq(U.els[textH].text, "3:00", "daylight by day: 3:00 until dusk")
    eq(I.els[I.h].file, "Icons/moon.png", "daylight by day: the moon")
    ok(I.els[I.h].visible and U.els[textH].visible, "daylight: text and icon shown")
    eq(#lines("VISIBLE moon 3:00 %(daylight%)"), 1, "daylight: VISIBLE line")
    W.sky["Time of Day"] = 1799.9
    tick()
    eq(U.els[textH].text, "0:01", "just before dusk: 0:01")
    eq(I.els[I.h].file, "Icons/moon.png", "just before dusk: still the moon")
    W.sky["Time of Day"] = 1800
    tick()
    eq(I.els[I.h].file, "Icons/sun.png", "at dusk: the sun")
    eq(U.els[textH].text, "12:00", "at dusk: the countdown wraps to the time until dawn")
    eq(#lines("ICON sun %(12:00 until dawn%)"), 1, "the flip is logged once")
    local n = #I.calls
    tick(3)
    eq(#I.calls, n, "no icon call while nothing changes")
    W.sky["Time of Day"] = 2100
    tick()
    eq(U.els[textH].text, "9:00", "by night: 9:00 until dawn")
    eq(I.els[I.h].file, "Icons/sun.png", "by night: the sun")
    W.sky["Time of Day"] = 0
    tick()
    eq(U.els[textH].text, "6:00", "midnight: 6:00 until dawn")
    W.sky["Time of Day"] = 600
    tick()
    eq(I.els[I.h].file, "Icons/moon.png", "at dawn: the moon again")
    eq(U.els[textH].text, "12:00", "at dawn: 12:00 until dusk")
end

do -- Time mode: the clock icon and the time as before; switching modes with the setting, no restart.
    boot()
    local core = newCore()
    local I = withImage(core)
    local U = core.ui
    connect(core)
    eq(#lines("^%[HudClock%] MODE Time$"), 1, "time: MODE line")
    W.sky = daySky(tod(10, 7), 600, 1800)
    tick()
    local textH = next(U.els)
    eq(U.els[textH].text, "10:07", "time mode: HH:MM")
    eq(I.els[I.h].file, "Icons/clock.png", "time mode: the clock icon")
    W.watchers[1]("mode", "Daylight")
    tick()
    eq(U.els[textH].text, "7:53", "switched to Daylight with no restart: 10:07 to 18:00 is 7:53")
    eq(I.els[I.h].file, "Icons/moon.png", "switched: the moon")
    W.watchers[1]("mode", "Bogus")
    eq(#lines("mode changed to Bogus"), 1, "a bad mode value is refused with one WARN")
    W.watchers[1]("mode", "Time")
    tick()
    eq(U.els[textH].text, "10:07", "switched back to Time")
    eq(I.els[I.h].file, "Icons/clock.png", "switched back: the clock icon")
end

do -- Sky without usable Dawn/Dusk: Time mode, one WARN. A missing sky behaves as today.
    for _, bad in ipairs{ { nil, 1800 }, { 600, nil }, { 0 / 0, 1800 }, { 900, 900 }, { 600, math.huge }, { 2500, 1800 } } do
        boot()
        local core = newCore{ mode = "Daylight" }
        local I = withImage(core)
        connect(core)
        W.sky = daySky(tod(10, 7), bad[1], bad[2])
        tick(3)
        local textH = next(core.ui.els)
        eq(core.ui.els[textH].text, "10:07", "bad sky " .. tostring(bad[1]) .. "/" .. tostring(bad[2]) .. ": falls back to the time")
        eq(I.els[I.h].file, "Icons/clock.png", "bad sky: the clock icon")
        eq(#lines("WARN daylight un"), 1, "bad sky: exactly one WARN over three ticks")
    end
    boot()
    local core = newCore{ mode = "Daylight" }
    withImage(core)
    connect(core)
    tick(2)
    eq(#lines("WARN"), 0, "no sky in daylight mode: hidden, no WARN")
end

do -- The icon's panel can't be made: the text alone in the corner as before, one WARN, both modes still work.
    boot()
    local core = newCore{ mode = "Daylight" }
    withImage(core)
    core.ui.panel.create = function() error("boom") end
    connect(core)
    local tspec = core.ui.calls[1][2]
    ok(tspec.id == "clock.time" and tspec.place.corner == "top-right" and tspec.place.panel == nil, "panel fails: the text is created in the corner")
    eq(#lines("WARN could not create the icon's panel"), 1, "panel fails: one WARN")
    W.sky = daySky(1500, 600, 1800)
    tick()
    eq(core.ui.els[next(core.ui.els)].text, "3:00", "panel fails: daylight still shows the countdown")
end

do -- Time of Day itself unusable (NaN): Time mode path takes over, one WARN, nothing raises.
    boot()
    local core = newCore{ mode = "Daylight" }
    withImage(core)
    connect(core)
    W.sky = daySky(0 / 0, 600, 1800)
    tick(3)
    eq(#lines("WARN daylight unreadable"), 1, "NaN Time of Day: one WARN over three ticks")
    eq(#lines("daylight%.%w+: "), 0, "NaN Time of Day: daylight.lua never raises")
end

do -- The warning is logged once per kind however the bad values change.
    boot()
    local core = newCore{ mode = "Daylight" }
    withImage(core)
    connect(core)
    W.sky = daySky(tod(10, 7), 900, 900)
    tick()
    W.sky["Dawn Time"], W.sky["Dusk Time"] = 1000, 1000
    tick()
    W.sky["Dawn Time"], W.sky["Dusk Time"] = 2500, 1000
    tick()
    eq(#lines("WARN daylight unusable"), 1, "bad values that change: still one WARN")
end

do -- A client's sky snap: the countdown rising by 1-2 minutes in the same state is held back; a bigger rise and a flip show.
    boot()
    local core = newCore{ mode = "Daylight" }
    withImage(core)
    connect(core)
    W.sky = daySky(1500, 600, 1800) -- 3:00 to dusk
    tick()
    local textH = next(core.ui.els)
    W.sky["Time of Day"] = 1490 -- 6 minutes earlier on the clock: 3:06, not a hold-back (more than 2)
    tick()
    eq(core.ui.els[textH].text, "3:06", "a rise of 6 minutes shows")
    W.sky["Time of Day"] = 1495 -- 3:03, a rise... no: it is lower than 3:06, a normal step down
    tick()
    eq(core.ui.els[textH].text, "3:03", "a step down shows")
    W.sky["Time of Day"] = 1493 -- 3:04: up by 1 within the same state, held back
    tick()
    eq(core.ui.els[textH].text, "3:03", "a rise of 1 minute is held back")
    W.sky["Time of Day"] = 1492 -- 3:05: up by 2, held back
    tick()
    eq(core.ui.els[textH].text, "3:03", "a rise of 2 minutes is held back")
    W.sky["Time of Day"] = 1450 -- 3:30: up by 27, shows
    tick()
    eq(core.ui.els[textH].text, "3:30", "a bigger rise shows (the host set the time back)")
end

do -- The icon can't be changed: one WARN however often the countdown changes, the text keeps working.
    boot()
    local core = newCore{ mode = "Daylight" }
    local I = withImage(core)
    local realSet = core.ui.image.set
    core.ui.image.set = function() error("boom") end
    connect(core)
    W.sky = daySky(1500, 600, 1800)
    tick()
    W.sky["Time of Day"] = 1490
    tick()
    W.sky["Time of Day"] = 1480
    tick()
    eq(#lines("WARN could not set the moon icon"), 1, "icon set fails: one WARN")
    eq(core.ui.els[next(core.ui.els)].text, "3:12", "icon set fails: the text still follows")
    core.ui.image.set = realSet
    W.sky["Time of Day"] = 1470
    tick()
    eq(I.els[I.h].file, "Icons/moon.png", "icon set works again: the icon is retried and set")
end

do -- The sky disappears mid-Daylight (map change), then a sky is back: hidden, then shown again.
    boot()
    local core = newCore{ mode = "Daylight" }
    local I = withImage(core)
    connect(core)
    W.sky = daySky(1500, 600, 1800)
    tick()
    local textH = next(core.ui.els)
    ok(core.ui.els[textH].visible and I.els[I.h].visible, "sky present: text and icon visible")
    W.sky.alive = false; W.sky = nil
    tick()
    ok(not core.ui.els[textH].visible and not I.els[I.h].visible, "sky gone: text and icon hidden")
    W.sky = daySky(1700, 600, 1800)
    tick()
    ok(core.ui.els[textH].visible and I.els[I.h].visible, "sky back: shown again")
    eq(core.ui.els[textH].text, "1:00", "sky back: the new sky's countdown")
end

do -- The icon can't be created after the panel exists: the panel goes, the text is alone in the corner.
    boot()
    local core = newCore{ mode = "Time" }
    local I = withImage(core)
    core.ui.image.create = function() error("boom") end
    connect(core)
    eq(I.removed, I.panels[1].h, "icon create fails: the panel is removed")
    local tspec = core.ui.calls[1][2]
    ok(tspec.place.corner == "top-right" and tspec.place.panel == nil, "icon create fails: the text is in the corner")
    eq(#lines("WARN could not create the icon"), 1, "icon create fails: one WARN")
end

do -- An invalid mode from settings at start: Time with one WARN.
    boot()
    local core = newCore{ mode = "Bogus" }
    connect(core)
    eq(#lines("WARN mode could not be read"), 1, "bad mode at start: one WARN")
    eq(#lines("^%[HudClock%] MODE Time$"), 1, "bad mode at start: Time")
end

do -- An old core without ui.image.file: no icon, the text works in both modes.
    boot()
    local core = newCore{ mode = "Daylight" }
    connect(core)
    W.sky = daySky(1500, 600, 1800)
    tick()
    eq(core.ui.els[next(core.ui.els)].text, "3:00", "no icon support: the countdown still shows")
    eq(#lines("no icons"), 1, "no icon support: one info line")
end

-- ---------------------------------------------------------------- a stopped sky (daylight story 5)
local function newState(started)
    local path = "/Game/Maps/SmallLoweIsland/SmallMap.SmallMap:PersistentLevel.BP_FirstPersonGameState_C_0"
    local g = { ["StartedGame?"] = started }
    function g:IsValid() return true end
    function g:GetFullName() return "BP_FirstPersonGameState_C " .. path end
    W.objects[path] = setmetatable(g, { __index = { alive = true } })
    return g
end
-- A Daylight clock by day (3:00 to dusk), animated at speed 1, in a started match (or not).
local function stoppedWorld(started)
    boot()
    local core = newCore{ mode = "Daylight" }
    local I = withImage(core)
    connect(core)
    W.sky = daySky(1500, 600, 1800)
    W.sky["Animate Time of Day"], W.sky["Time Speed"], W.sky["Use System Time"] = true, 1.0, false
    W.gs = newState(started)
    tick()
    local textH = next(core.ui.els)
    return { I = I, core = core, shown = function() return core.ui.els[textH].text .. " " .. I.els[I.h].file end }
end
local DAY, TIME = "3:00 Icons/moon.png", "15:00 Icons/clock.png"
local STOPPED = "WARN daylight stopped .*; showing the time instead$"

for _, c in ipairs{ { "animate off", "Animate Time of Day", false, "'Animate Time of Day' is false", true },
                    { "speed 0", "Time Speed", 0, "'Time Speed' is 0", 1.0 } } do
    local name, key, value, why, moving = c[1], c[2], c[3], c[4], c[5]
    local w = stoppedWorld(true)
    eq(w.shown(), DAY, name .. ": moving sky, the countdown")
    W.sky[key] = value
    tick(39)
    eq(w.shown(), DAY, name .. ": under 10 s stays Daylight")
    eq(#lines(STOPPED), 0, name .. ": under 10 s no line")
    tick()
    eq(w.shown(), TIME, name .. ": held 10 s: HH:MM with the clock icon")
    tick(100)
    eq(w.shown(), TIME, name .. ": stays on the time while stopped")
    eq(#lines("^%[HudClock%] WARN daylight stopped %(" .. why:gsub("%p", "%%%0") .. "%); showing the time instead$"), 1, name .. ": one WARN naming why")
    W.sky[key] = moving
    tick()
    eq(w.shown(), DAY, name .. ": moving again: Daylight returns at once")
    W.sky[key] = value
    tick(39)
    eq(w.shown(), DAY, name .. ": the count starts over after it moved")
    tick()
    eq(w.shown(), TIME, name .. ": stopped again for 10 s: the time")
    eq(#lines(STOPPED), 1, name .. ": still one WARN")
end

do -- A short stop, then moving, then another short stop: the two don't add up.
    local w = stoppedWorld(true)
    for _ = 1, 3 do
        W.sky["Animate Time of Day"] = false
        tick(30)
        W.sky["Animate Time of Day"] = true
        tick()
    end
    eq(w.shown(), DAY, "short stops don't add up")
    eq(#lines(STOPPED), 0, "short stops: no line")
end

do -- The lobby (and the menu): the sky isn't animated and the match hasn't started.
    local w = stoppedWorld(false)
    W.sky["Animate Time of Day"] = false
    tick(200)
    eq(w.shown(), DAY, "lobby: stays Daylight")
    eq(#lines("WARN"), 0, "lobby: no line")
    W.gs["StartedGame?"] = true
    tick(39)
    eq(w.shown(), DAY, "match just started, sky not yet: still Daylight")
    W.sky["Animate Time of Day"] = true
    tick(100)
    eq(#lines("WARN"), 0, "the sky starts within 10 s: no line")
end

do -- Not stopped: system time, an unreadable or odd flag, no game state.
    for _, c in ipairs{ { "Use System Time", true }, { "Use System Time", nil }, { "Time Speed", "0" }, { "Animate Time of Day", nil } } do
        local w = stoppedWorld(true)
        W.sky["Animate Time of Day"] = false
        W.sky[c[1]] = c[2]
        tick(100)
        eq(w.shown(), DAY, "not stopped: " .. c[1] .. " = " .. tostring(c[2]))
        eq(#lines("WARN"), 0, "not stopped: no line (" .. c[1] .. " = " .. tostring(c[2]) .. ")")
    end
    local w = stoppedWorld(true)
    W.sky["Animate Time of Day"] = false
    W.gs = nil
    for k in pairs(W.objects) do if k:find("GameState") then W.objects[k] = nil end end
    W.loadMapHooks[1]() -- forget the remembered game state
    tick(100)
    eq(w.shown(), DAY, "not stopped: no game state")
    eq(#lines("WARN"), 0, "no game state: no line")
end

do -- A map change and a mode change start the 10 s again.
    local w = stoppedWorld(true)
    W.sky["Animate Time of Day"] = false
    tick(30)
    W.loadMapHooks[1]()
    tick(39)
    eq(w.shown(), DAY, "map change restarts the count")
    W.watchers[1]("mode", "Time")
    tick()
    W.watchers[1]("mode", "Daylight")
    tick(39)
    eq(w.shown(), DAY, "mode change restarts the count")
    tick()
    eq(w.shown(), TIME, "then 10 s: the time")
end

do -- Equal dawn and dusk: the time and the clock icon at once, one WARN, in a moving sky.
    local w = stoppedWorld(true)
    W.sky["Dusk Time"] = 600
    tick(3)
    eq(w.shown(), TIME, "dawn == dusk: HH:MM with the clock icon")
    eq(#lines("WARN daylight unusable"), 1, "dawn == dusk: one WARN")
end

-- ---------------------------------------------------------------- real time (daylight story 2)
local SHOWN_STUCK = " ||"
-- A RealTime clock on the stock sky (2 units a second) in a clock the test drives: run(seconds) moves the sky at
-- w.rate units a second, one tick each 250 ms.
local function realWorld(over)
    boot()
    local w = { t = 0, rate = 2 }
    local core = newCore{ mode = "RealTime", micros = function() return math.floor(w.t * 1e6) end }
    local I = withImage(core)
    connect(core)
    W.sky = daySky(1400, 600, 1800)
    for k, v in pairs{ ["Animate Time of Day"] = true, ["Time Speed"] = 1.0, ["Use System Time"] = false,
                       ["Simulate Real Sun"] = false, ["Day Length"] = 10, ["Night Length"] = 10 } do W.sky[k] = v end
    for k, v in pairs(over or {}) do W.sky[k] = v end
    W.gs = newState(true)
    tick()
    local textH = next(core.ui.els)
    w.core = core
    w.shown = function() return core.ui.els[textH].text end
    w.icon = function() return I.els[I.h].file end
    w.run = function(seconds)
        for _ = 1, math.floor(seconds * 4 + 0.5) do
            w.t = w.t + 0.25
            W.sky["Time of Day"] = (W.sky["Time of Day"] + w.rate * 0.25) % 2400
            tick()
        end
    end
    return w
end

do -- M1-M3: M:SS from the sky's settings at once, the icon of what is coming, the flip.
    local w = realWorld()
    eq(#lines("^%[HudClock%] MODE RealTime$"), 1, "real: MODE line")
    eq(w.shown(), "3:20", "M1: day, 3:20 at the first tick")
    eq(w.icon(), "Icons/moon.png", "M1: the moon")
    w.run(20)
    eq(w.shown(), "3:00", "real: drops by the elapsed seconds")
    W.sky["Time of Day"] = 2300; w.run(0); w.t = w.t + 0.25; tick()
    eq(w.shown(), "5:50", "M2: night around midnight")
    eq(w.icon(), "Icons/sun.png", "M2: the sun")
    W.sky["Time of Day"] = 1799.9; w.t = w.t + 0.25; tick()
    eq(w.shown(), "0:01", "M3: just before dusk")
    eq(w.icon(), "Icons/moon.png", "M3: still the moon")
    W.sky["Time of Day"] = 1800; w.t = w.t + 0.25; tick()
    eq(w.shown(), "10:00", "M3: the whole night")
    eq(w.icon(), "Icons/sun.png", "M3: the sun")
    eq(#lines("ICON sun %(10:00 until dawn%)"), 1, "M3: the flip logged")
    eq(#lines("using the measured rate"), 0, "no disagreement line")
end

do -- M4: unequal halves
    local w = realWorld{ ["Day Length"] = 20 }
    w.rate = 1
    eq(w.shown(), "6:40", "M4: a 20 min day at 1 unit a second")
end

for _, c in ipairs{ { "animate off", "Animate Time of Day", false, true }, { "speed 0", "Time Speed", 0, 1.0 } } do -- M5
    local w = realWorld()
    w.run(5)
    W.sky[c[2]] = c[3]; w.rate = 0
    w.t = w.t + 0.25; tick()
    eq(w.shown(), "3:54" .. SHOWN_STUCK, "M5 " .. c[1] .. ": the game-time countdown and the marker at once")
    eq(w.icon(), "Icons/moon.png", "M5 " .. c[1] .. ": the icon stays")
    w.run(30)
    eq(w.shown(), "3:54" .. SHOWN_STUCK, "M5 " .. c[1] .. ": no 10 s fallback to the time")
    eq(#lines("daylight stopped"), 0, "M5 " .. c[1] .. ": no WARN")
    W.sky[c[2]] = c[4]; w.rate = 2
    w.run(0.25)
    eq(w.shown(), "3:15", "M5 " .. c[1] .. ": the real countdown returns at once")
end

do -- M6: Time of Day not advancing
    local w = realWorld()
    w.run(5)
    w.rate = 0
    w.run(1.75)
    eq(w.shown(), "3:15", "M6: under 2 s the countdown stays")
    w.run(0.25)
    eq(w.shown(), "3:54" .. SHOWN_STUCK, "M6: 2 s unchanged: the marker")
    w.rate = 2
    w.run(0.25)
    eq(w.shown(), "3:15", "M6: moving again: the real countdown at once")
end

for i, c in ipairs{ { "Day Length", 0 }, { "Day Length", -5 }, { "Day Length", 0 / 0 }, { "Simulate Real Sun", true }, { "Use System Time", true },
                    { "Time Speed", -1 } } do -- M7
    local w = realWorld{ [c[1]] = c[2] }
    ok(w.shown() == "3:54" or w.shown() == "4:00", "M7 " .. i .. ": no rate: game-time H:MM, no marker", w.shown())
    w.run(13)
    ok(w.shown():match("^3:0%d$") ~= nil, "M7 " .. i .. ": the measured rate then gives M:SS", w.shown())
    eq(#lines("using the measured rate"), 0, "M7 " .. i .. ": no disagreement line")
    eq(#lines("WARN"), 0, "M7 " .. i .. ": no error or warning")
end

do -- M8: the measured rate disagrees: used, one INFO line per match.
    local w = realWorld()
    w.rate = 4
    w.run(13)
    eq(#lines("^%[HudClock%] RATE the sky's time runs at 4%.0000 units a second, its settings say 2%.0000; using the measured rate$"), 1, "M8: one INFO line naming both")
    eq(w.shown(), "1:27", "M8: the measured rate counts: (1800 - 1452) / 4")
    W.sky["Time of Day"] = 700; w.run(20)
    eq(#lines("using the measured rate"), 1, "M8: still one line after a restart")
    W.loadMapHooks[1](); W.sky["Time of Day"] = 700; w.run(20)
    eq(#lines("using the measured rate"), 2, "M8: once per match")
end

do -- M9: jumps, a flip and a speed change: no false INFO line.
    local w = realWorld()
    w.run(15)
    W.sky["Time of Day"] = W.sky["Time of Day"] + 100; w.run(15)
    W.sky["Time of Day"] = 1798; w.run(15)
    W.sky["Time Speed"] = 0.5
    w.run(1.5) -- the sky still runs at the old rate (its cache)
    w.rate = 1
    w.run(20)
    W.sky["Time of Day"] = 800; w.run(15)
    eq(#lines("using the measured rate"), 0, "M9: no false INFO line")
    eq(w.shown(), "16:25", "M9: the new rate counts: (1800 - 815) / 1")
end

do -- the DEBUG RATE line, once a window
    boot{ dev = "return { debug = true }" }
    local t = 0
    local core = newCore{ mode = "RealTime", micros = function() return math.floor(t * 1e6) end }
    connect(core)
    W.sky = daySky(700, 600, 1800)
    for k, v in pairs{ ["Animate Time of Day"] = true, ["Time Speed"] = 1.0, ["Use System Time"] = false,
                       ["Simulate Real Sun"] = false, ["Day Length"] = 10, ["Night Length"] = 10 } do W.sky[k] = v end
    for _ = 1, 100 do t = t + 0.25; W.sky["Time of Day"] = W.sky["Time of Day"] + 0.5; tick() end
    eq(#lines("^%[HudClock%] DEBUG RATE computed=2%.0000 measured=2%.0000$"), 1, "RATE: one DEBUG line once measured")
end

do -- M10: a client's snap: a rise of 1-2 s in the same half is held, more shows.
    local w = realWorld()
    w.run(1)
    eq(w.shown(), "3:19", "M10: before the snap")
    W.sky["Time of Day"] = 1398.5 -- 3:21
    w.rate = 0; w.run(0.25)
    eq(w.shown(), "3:19", "M10: a rise of 2 s is held")
    W.sky["Time of Day"] = 1394; w.run(0.25)
    eq(w.shown(), "3:23", "M10: a rise of 4 s shows")
end

do -- M11: dawn == dusk: the time with the clock icon.
    local w = realWorld()
    W.sky["Dusk Time"] = 600
    w.run(1)
    eq(w.shown(), "14:01", "M11: the time")
    eq(w.icon(), "Icons/clock.png", "M11: the clock icon")
    eq(#lines("WARN daylight unusable"), 1, "M11: one WARN")
end

do -- Without core.clock the ticks are the clock; a mode change forgets the measurement.
    boot()
    local core = newCore{ mode = "RealTime", clock = false }
    connect(core)
    W.sky = daySky(700, 600, 1800)
    W.sky["Animate Time of Day"], W.sky["Time Speed"], W.sky["Use System Time"] = true, 1.0, true
    local textH
    for _ = 1, 60 do W.sky["Time of Day"] = W.sky["Time of Day"] + 0.5; tick(); textH = textH or next(core.ui.els) end
    ok(core.ui.els[textH].text:match("^8:%d%d$") ~= nil, "no core.clock: measured from ticks", core.ui.els[textH].text)
    W.watchers[1]("mode", "Daylight"); tick()
    W.watchers[1]("mode", "RealTime"); tick()
    ok(core.ui.els[textH].text:match("^10:%d%d$") ~= nil, "mode change: the game time again until measured", core.ui.els[textH].text)
    eq(#lines("mode changed"), 0, "RealTime is a valid mode")
end

loadfile = realLoadfile
io.stdout:write(("main_test: %d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
