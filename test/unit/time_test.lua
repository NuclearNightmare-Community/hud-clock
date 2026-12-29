-- Unit tests for Scripts/time.lua outside the game (clock story 2, acceptance 2 and the robustness of read()).
-- The sky and UE4SS's globals are stubbed with plain Lua tables, so this checks the clock's own logic, not the engine.
-- Run from the repo root with any standalone Lua 5.3 or 5.4:  texlua test/unit/time_test.lua
local ROOT = (arg and arg[0] or ""):match("^(.*)[/\\]test[/\\]unit[/\\][^/\\]+$") or "."
package.path = ROOT .. "/Scripts/?.lua;" .. package.path

local passed, failed = 0, 0
local function ok(cond, name, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")) end
end
local function eq(got, want, name) ok(got == want, name, "got " .. tostring(got) .. ", want " .. tostring(want)) end
local function raises(fn, text, name)
    local okP, err = pcall(fn)
    ok(not okP and tostring(err):find(text, 1, true) ~= nil, name, okP and "did not raise" or err)
end

-- ---------------------------------------------------------------- fake engine
local objects, calls = {}, { find = 0, static = 0, hms = 0 }
local function newSky(path, tod)
    local s = { path = path, alive = true }
    s["Time of Day"] = tod
    function s:IsValid() return self.alive end
    function s:GetFullName() return "Ultra_Dynamic_Sky_C " .. self.path end
    -- UE4SS stores each out parameter in the table passed at its position, under the parameter's name.
    s["Time Of Day to H/M/S"] = function(self, t, oh, om, os_, of)
        calls.hms = calls.hms + 1
        local x = (t % 2400) / 100
        local hour = math.floor(x)
        local mf = (x - hour) * 60
        local minute = math.floor(mf)
        oh.Hour, om.Minute, os_.Second, of["Second Fraction"] = hour, minute, math.floor((mf - minute) * 60), 0.0
    end
    objects[path] = s
    return s
end
local INVALID = { IsValid = function() return false end }
local firstSky -- what FindFirstOf("Ultra_Dynamic_Sky_C") returns
local firstState -- what FindFirstOf("BP_FirstPersonGameState_C") returns
function FindFirstOf(cls)
    if cls == "BP_FirstPersonGameState_C" then
        calls.state = (calls.state or 0) + 1
        return firstState or INVALID
    end
    calls.find = calls.find + 1
    assert(cls == "Ultra_Dynamic_Sky_C", cls)
    return firstSky or INVALID
end
function StaticFindObject(path)
    calls.static = calls.static + 1
    local o = objects[path]
    return (o and o.alive) and o or INVALID
end

local time = require("time")

-- ---------------------------------------------------------------- format (story 2, AC 2)
eq(time.format(0, 0, 1), "00:00", "format 00:00")
eq(time.format(9, 5, 1), "09:05", "format 09:05")
eq(time.format(23, 59, 1), "23:59", "format 23:59")
eq(time.format(24, 0, 1), "00:00", "format 24:00 wraps to 00:00")
eq(time.format(25, 10, 1), "01:10", "format 25:10 wraps to 01:10")
eq(time.format(48, 30, 1), "00:30", "format 48:30 wraps to 00:30")
eq(time.format(-1, 15, 1), "23:15", "format a negative hour wraps backwards")
eq(time.format(10, 60, 1), "11:00", "format minute 60 carries into the hour")
eq(time.format(23, 60, 1), "00:00", "format 23:60 carries and wraps")
eq(time.format(10.9, 7.99, 1), "10:07", "format floors fractional inputs")

-- Rounding is down, never up.
eq(time.format(10, 7, 5), "10:05", "n=5: 10:07 shows 10:05")
eq(time.format(10, 4, 5), "10:00", "n=5: 10:04 shows 10:00")
eq(time.format(10, 5, 5), "10:05", "n=5: 10:05 shows 10:05")
eq(time.format(10, 59, 5), "10:55", "n=5: 10:59 shows 10:55")
eq(time.format(10, 7, 1), "10:07", "n=1: exact")
eq(time.format(10, 59, 60), "10:00", "n=60: whole hours")
eq(time.format(0, 0, 60), "00:00", "n=60: midnight")
eq(time.format(10, 13, 7), "10:07", "n=7: rounded within the hour")
eq(time.format(10, 59, 7), "10:56", "n=7: last step of the hour")

-- Every minute of the day matches the Journal map's own formatting for n = 1 (MapWidget_C.GetText_0: hour > 9 ?
-- str : "0" .. str, the same for the minute).
local function mapText(h, m)
    local hs = h > 9 and tostring(h) or ("0" .. h)
    local ms = m > 9 and tostring(m) or ("0" .. m)
    return hs .. ":" .. ms
end
do
    local bad = 0
    for h = 0, 23 do for m = 0, 59 do if time.format(h, m, 1) ~= mapText(h, m) then bad = bad + 1 end end end
    eq(bad, 0, "n=1: all 1440 minutes match the map's formatting")
end

-- ---------------------------------------------------------------- boundary (story 2, AC 2)
-- Over a whole day, for each n: the boundary changes exactly when the shown text changes, which is exactly at the
-- minutes that are multiples of n within their hour; for n dividing 60 that's the same as (h*60 + m) // n.
for _, n in ipairs({ 1, 2, 5, 10, 15, 30, 60, 7, 13, 59 }) do
    local mismatched, offMultiple, formulaDiff = 0, 0, 0
    local prevB, prevText, prevF = time.boundary(23, 59, n), time.format(23, 59, n), (23 * 60 + 59) // n
    for t = 0, 1439 do
        local h, m = t // 60, t % 60
        local b, text, f = time.boundary(h, m, n), time.format(h, m, n), t // n
        local changed, textChanged = b ~= prevB, text ~= prevText
        if changed ~= textChanged then mismatched = mismatched + 1 end
        if changed ~= (m % n == 0) then offMultiple = offMultiple + 1 end
        if 60 % n == 0 and t > 0 and (changed ~= (f ~= prevF)) then formulaDiff = formulaDiff + 1 end
        prevB, prevText, prevF = b, text, f
    end
    eq(mismatched, 0, "n=" .. n .. ": boundary changes exactly when the text changes")
    eq(offMultiple, 0, "n=" .. n .. ": boundary changes exactly at multiples of n")
    if 60 % n == 0 then eq(formulaDiff, 0, "n=" .. n .. ": same change points as (h*60 + m) // n") end
end
ok(math.type(time.boundary(10, 7, 5)) == "integer", "boundary is an integer")
eq(time.boundary(24, 0, 1), time.boundary(0, 0, 1), "boundary wraps like format")

-- Bad arguments raise a clean error naming the function.
raises(function() time.format("10", 0, 1) end, "time.format: hour must be a finite number", "format: string hour")
raises(function() time.format(10, nil, 1) end, "time.format: minute must be a finite number", "format: nil minute")
raises(function() time.format(0 / 0, 0, 1) end, "time.format: hour must be a finite number", "format: NaN hour")
raises(function() time.format(math.huge, 0, 1) end, "time.format: hour must be a finite number", "format: inf hour")
raises(function() time.format(10, 0, 0) end, "time.format: n must be an integer from 1 to 60", "format: n=0")
raises(function() time.format(10, 0, 61) end, "n must be an integer from 1 to 60", "format: n=61")
raises(function() time.format(10, 0, 1.5) end, "n must be an integer from 1 to 60", "format: n=1.5")
raises(function() time.boundary(10, 0, "5") end, "time.boundary: n must be an integer", "boundary: string n")

-- ---------------------------------------------------------------- slot and shouldShow (story 5)
-- slot: consecutive positions in the day, one per shown value; equal exactly when boundary is.
for _, n in ipairs({ 1, 2, 5, 7, 13, 15, 59, 60 }) do
    local _, perDay = time.slot(0, 0, n)
    local prev, steps, wrong, mismatch = nil, 0, 0, 0
    local prevB
    for t = 0, 1439 do
        local h, m = t // 60, t % 60
        local s, pd = time.slot(h, m, n)
        local b = time.boundary(h, m, n)
        if pd ~= perDay or s < 0 or s >= perDay then wrong = wrong + 1 end
        if prev ~= nil then
            if (s ~= prev) ~= (b ~= prevB) then mismatch = mismatch + 1 end
            if s ~= prev then steps = steps + 1; if s ~= prev + 1 then wrong = wrong + 1 end end
        end
        prev, prevB = s, b
    end
    eq(prev, perDay - 1, "slot n=" .. n .. ": the day's last slot is perDay - 1")
    eq(steps, perDay - 1, "slot n=" .. n .. ": every slot of the day is used once")
    eq(wrong, 0, "slot n=" .. n .. ": consecutive, in range")
    eq(mismatch, 0, "slot n=" .. n .. ": changes exactly when boundary does")
end
do
    local s, pd = time.slot(23, 59, 1); ok(s == 1439 and pd == 1440, "slot n=1: 23:59 -> 1439 of 1440", s .. " " .. pd)
    s, pd = time.slot(23, 59, 5); ok(s == 287 and pd == 288, "slot n=5: 23:59 -> 287 of 288", s .. " " .. pd)
    s, pd = time.slot(24, 0, 5); ok(s == 0 and pd == 288, "slot n=5: 24:00 wraps to 0", s .. " " .. pd)
    raises(function() time.slot(10, 0, 0) end, "time.slot: n must be an integer from 1 to 60", "slot: n=0")
end
-- shouldShow: nil, same, ahead, 1-2 behind held back, 3 behind shown, the midnight wrap, a forced jump.
eq(time.shouldShow(nil, 600, 1440), true, "shouldShow: nothing shown yet -> show")
eq(time.shouldShow(600, 600, 1440), false, "shouldShow: same slot -> no change")
eq(time.shouldShow(600, 601, 1440), true, "shouldShow: +1 -> show")
eq(time.shouldShow(600, 599, 1440), false, "shouldShow: -1 -> held back (client snap)")
eq(time.shouldShow(600, 598, 1440), false, "shouldShow: -2 -> held back (client snap)")
eq(time.shouldShow(600, 597, 1440), true, "shouldShow: -3 -> show (time set back)")
eq(time.shouldShow(1439, 0, 1440), true, "shouldShow: wrap 1439 -> 0 with n=1 -> show")
eq(time.shouldShow(287, 0, 288), true, "shouldShow: wrap 287 -> 0 with n=5 -> show")
eq(time.shouldShow(0, 1439, 1440), false, "shouldShow: 0 -> 1439 is one back across midnight -> held back")
eq(time.shouldShow(1, 1439, 1440), false, "shouldShow: 1 -> 1439 is two back across midnight -> held back")
eq(time.shouldShow(1, 1438, 1440), true, "shouldShow: 1 -> 1438 is three back across midnight -> show")
eq(time.shouldShow(600, 720, 1440), true, "shouldShow: +120 -> show")
eq(time.shouldShow(1400, 80, 1440), true, "shouldShow: +120 across midnight -> show")
eq(time.shouldShow(120, 0, 288), true, "shouldShow: n=5 far back -> show")
eq(time.shouldShow(120, 119, 288), false, "shouldShow: n=5 one slot back -> held back")
raises(function() time.shouldShow(600, 1440, 1440) end, "time.shouldShow: slot must be an integer from 0 to perDay - 1", "shouldShow: slot out of range")
raises(function() time.shouldShow(600, 1.5, 1440) end, "time.shouldShow: slot must be", "shouldShow: fractional slot")
raises(function() time.shouldShow("600", 601, 1440) end, "time.shouldShow: last must be nil or an integer", "shouldShow: string last")
raises(function() time.shouldShow(600, 601, 4) end, "time.shouldShow: perDay must be an integer above 4", "shouldShow: tiny perDay")

-- ---------------------------------------------------------------- read (story 2, AC 4 and 5)
do
    firstSky = nil
    local h, why = time.read()
    ok(h == nil and why == "no sky", "read: no sky -> nil, 'no sky'", tostring(h) .. " " .. tostring(why))
end
do
    local sky = newSky("/Game/Maps/SmallLoweIsland/SmallMap.SmallMap:PersistentLevel.Ultra_Dynamic_Sky_C_0", 1037.5)
    firstSky = sky
    local h, m = time.read()
    ok(h == 10 and m == 22, "read: 1037.5 -> 10:22", tostring(h) .. ":" .. tostring(m))
    ok(math.type(h) == "integer" and math.type(m) == "integer", "read: integers")
    eq(time.skyPath(), sky.path, "read: remembers the sky's path, not the object")
    local f0, s0 = calls.find, calls.static
    sky["Time of Day"] = 2399.99
    h, m = time.read()
    ok(h == 23 and m == 59, "read: 2399.99 -> 23:59 (100 units per hour)", tostring(h) .. ":" .. tostring(m))
    ok(calls.find == f0 and calls.static == s0 + 1, "read: second call re-finds by path (StaticFindObject), no FindFirstOf scan",
        ("find +%d static +%d"):format(calls.find - f0, calls.static - s0))
    sky["Time of Day"] = 2400.0
    h, m = time.read()
    ok(h == 0 and m == 0, "read: 2400 -> 00:00 (the sky wraps Time % 2400)", tostring(h) .. ":" .. tostring(m))

    -- The sky goes away (map change): path no longer resolves, FindFirstOf finds nothing.
    sky.alive = false; firstSky = nil
    h, m = time.read()
    ok(h == nil and m == "no sky" and time.skyPath() == nil, "read: dead sky -> no sky, path forgotten", tostring(m))

    -- A new sky in the next match is found by FindFirstOf.
    local sky2 = newSky("/Game/Maps/Forest.Forest:PersistentLevel.Ultra_Dynamic_Sky_C_0", 600)
    firstSky = sky2
    h, m = time.read()
    ok(h == 6 and m == 0 and time.skyPath() == sky2.path, "read: new sky found", tostring(h) .. ":" .. tostring(m))

    -- forget(): the next read scans again.
    time.forget()
    local f1 = calls.find
    time.read()
    eq(calls.find, f1 + 1, "forget: next read uses FindFirstOf")

    -- The conversion is done in Lua and checked against the sky's function once per sky (and after forget()).
    local hms0 = calls.hms
    time.forget(); time.takeNote()
    h, m = time.read()
    local note, level = time.takeNote()
    ok(h == 6 and m == 0 and level == "info" and tostring(note):find("^VERIFY 600%.0000 %-> 06:00, the same as 'Time Of Day to H/M/S'"),
        "check: once per sky, logged as VERIFY", tostring(note))
    eq(calls.hms, hms0 + 1, "check: one call of the sky's function")
    time.read(); time.read()
    eq(calls.hms, hms0 + 1, "check: later reads don't call the function")
    ok(time.takeNote() == nil, "check: the note is given once")

    -- The function is missing after a patch: the Lua conversion goes on, with one WARN note.
    local saved = sky2["Time Of Day to H/M/S"]
    sky2["Time Of Day to H/M/S"] = nil
    time.forget()
    h, m = time.read()
    note, level = time.takeNote()
    ok(h == 6 and m == 0 and level == "warn" and tostring(note):find("could not check the conversion", 1, true) and tostring(note):find("is missing", 1, true),
        "check: function missing -> Lua's time and a WARN note", tostring(note))
    -- It throws: same, one line.
    sky2["Time Of Day to H/M/S"] = function() error("boom\nsecond line") end
    time.forget()
    h, m = time.read()
    note, level = time.takeNote()
    ok(h == 6 and level == "warn" and tostring(note):find("boom", 1, true) and not tostring(note):find("\n", 1, true), "check: function throws -> one-line WARN note", tostring(note))
    -- No out values.
    sky2["Time Of Day to H/M/S"] = function() end
    time.forget()
    h, m = time.read()
    note, level = time.takeNote()
    ok(h == 6 and level == "warn" and tostring(note):find("returned no hour/minute", 1, true), "check: no out values -> WARN note", tostring(note))
    -- The function disagrees: its answer wins, now and for the rest of the session.
    sky2["Time Of Day to H/M/S"] = function(self, t, oh, om) oh.Hour = 7; om.Minute = 1 end
    time.forget()
    h, m = time.read()
    note, level = time.takeNote()
    ok(h == 7 and m == 1 and level == "warn" and tostring(note):find("using the sky's function from now on", 1, true), "check: disagreement -> the function's answer, WARN", tostring(note))
    local hms1 = calls.hms
    sky2["Time Of Day to H/M/S"] = function(self, t, oh, om) calls.hms = calls.hms + 1; oh.Hour = 7; om.Minute = 2 end
    h, m = time.read()
    ok(h == 7 and m == 2 and calls.hms == hms1 + 1, "check: after a disagreement every read uses the function", tostring(h) .. ":" .. tostring(m))
    -- From here on the function is in use: a missing one is now a read error.
    sky2["Time Of Day to H/M/S"] = nil
    h, m = time.read()
    ok(h == nil and tostring(m):find("'Time Of Day to H/M/S' is missing", 1, true), "function in use and missing -> nil, reason", tostring(m))
    sky2["Time Of Day to H/M/S"] = function() error("boom\nsecond line") end
    h, m = time.read()
    ok(h == nil and tostring(m):find("read failed: ", 1, true) and not tostring(m):find("\n", 1, true), "function in use and throws -> nil, one-line reason", tostring(m))
    sky2["Time Of Day to H/M/S"] = saved
    -- Time of Day isn't a number.
    sky2["Time of Day"] = nil
    h, m = time.read()
    ok(h == nil and tostring(m):find("is not a number", 1, true), "read: Time of Day not a number -> nil, reason", tostring(m))
    sky2["Time of Day"] = 1205
    h, m = time.read()
    ok(h == 12 and m == 3, "read: recovers once the sky reads again", tostring(h) .. ":" .. tostring(m))
    -- IsValid throwing is treated as not valid.
    sky2.IsValid = function() error("freed") end
    firstSky = nil
    h, m = time.read()
    ok(h == nil and m == "no sky", "read: IsValid throwing -> no sky", tostring(m))
    -- A class default object is never taken for the live sky.
    local cdo = newSky("/Game/UltraDynamicSky/Blueprints/Ultra_Dynamic_Sky.Default__Ultra_Dynamic_Sky_C", 1000)
    firstSky = cdo
    h, m = time.read()
    ok(h == nil and m == "no sky", "read: CDO ignored", tostring(m))
end

-- ---------------------------------------------------------------- readStopped (daylight story 5)
do
    time.forget()
    local sky = newSky("/Game/Maps/A.A:PersistentLevel.Ultra_Dynamic_Sky_C_0", 1000)
    sky["Animate Time of Day"], sky["Time Speed"], sky["Use System Time"] = true, 1.0, false
    local state = { alive = true, ["StartedGame?"] = true }
    function state:IsValid() return self.alive end
    function state:GetFullName() return "BP_FirstPersonGameState_C /Game/Maps/A.A:PersistentLevel.BP_FirstPersonGameState_C_0" end
    objects["/Game/Maps/A.A:PersistentLevel.BP_FirstPersonGameState_C_0"] = state
    firstSky, firstState, calls.state = sky, state, 0

    eq(time.readStopped(), nil, "readStopped: a moving sky is not stopped")
    eq(calls.state, 0, "readStopped: no game state lookup while the sky moves")
    sky["Animate Time of Day"] = false
    eq(time.readStopped(), "'Animate Time of Day' is false", "readStopped: animate off in a started match")
    time.readStopped()
    eq(calls.state, 1, "readStopped: the game state is found once, then by path")
    state["StartedGame?"] = false
    eq(time.readStopped(), nil, "readStopped: lobby (not started) is not stopped")
    state["StartedGame?"] = 1
    eq(time.readStopped(), nil, "readStopped: a started flag of another type is not stopped")
    state["StartedGame?"] = nil
    eq(time.readStopped(), nil, "readStopped: a missing started flag is not stopped")
    state["StartedGame?"] = true
    sky["Animate Time of Day"], sky["Time Speed"] = true, 0
    eq(time.readStopped(), "'Time Speed' is 0", "readStopped: speed 0")
    sky["Use System Time"] = true
    eq(time.readStopped(), nil, "readStopped: system time")
    sky["Use System Time"] = nil
    eq(time.readStopped(), nil, "readStopped: an unreadable flag")
    sky["Use System Time"] = false
    state.alive = false; firstState = nil
    eq(time.readStopped(), nil, "readStopped: no game state")
    state.alive = true; firstState = state
    local bad = setmetatable({}, { __index = function(_, k)
        if k == "IsValid" then return function() return true end end
        if k == "GetFullName" then return function() return "X /Game/Maps/A.A:PersistentLevel.Bad_0" end end
        error("boom")
    end })
    time.forget(); firstSky = bad
    eq(time.readStopped(), nil, "readStopped: a read that throws is not stopped, nothing raises")
    time.forget(); firstSky = sky
    local f = calls.state
    time.readStopped()
    eq(calls.state, f + 1, "forget: the game state is looked up again")

    -- With core's weak handles the game state is kept as a handle, freed on forget.
    local live, freed = {}, 0
    time.useHandles(function(o) live[#live + 1] = o; return #live end, function(h) return live[h] end, function(h) live[h] = nil; freed = freed + 1 end)
    time.forget(); freed = 0
    time.readStopped(); time.readStopped()
    eq(#live, 2, "handles: one for the sky, one for the game state")
    time.forget()
    eq(freed, 2, "handles: both freed on forget")
end

-- ---------------------------------------------------------------- readRate (daylight story 2)
do
    time.useHandles(nil, nil, nil)
    local live = {}
    time.useHandles(function(o) live[#live + 1] = o; return #live end, function(h) return live[h] end, function(h) live[h] = nil end)
    time.forget()
    local sky = newSky("/Game/Maps/R.R:PersistentLevel.Ultra_Dynamic_Sky_C_0", 1000)
    sky["Animate Time of Day"], sky["Time Speed"], sky["Use System Time"] = true, 1.5, false
    sky["Simulate Real Sun"], sky["Day Length"], sky["Night Length"] = false, 10, 20
    firstSky = sky
    local r = time.readRate()
    ok(r.animate == true and r.speed == 1.5 and r.system == false and r.simulate == false and r.dayLength == 10 and r.nightLength == 20,
        "readRate: the six values")
    sky["Day Length"] = 30
    eq(time.readRate().dayLength, 30, "readRate: read live")
    time.forget()
    firstSky = setmetatable({}, { __index = function(_, k)
        if k == "IsValid" then return function() return true end end
        if k == "GetFullName" then return function() return "X /Game/Maps/R.R:PersistentLevel.Bad_1" end end
        error("boom")
    end })
    local okR, t = pcall(time.readRate)
    ok(okR and next(t) == nil, "readRate: a read that throws gives an empty table")
    time.forget(); firstSky = nil
    ok(next(time.readRate()) == nil, "readRate: no sky gives an empty table")
end

-- hmFromTod is the decompiled formula: compare with it over a dense sweep of Time of Day.
do
    local bad = 0
    for i = 0, 240000 do
        local t = i * 0.01 + (i % 7) * 1e-4
        local x = (t % 2400) / 100
        local hh = math.floor(x)
        local mf = (x - hh) * 60
        local h2, m2 = time.hmFromTod(t)
        if h2 ~= hh or m2 ~= math.floor(mf) then bad = bad + 1 end
    end
    eq(bad, 0, "hmFromTod: same as the sky's formula over 240001 values")
    local h, m = time.hmFromTod(2400.0); ok(h == 0 and m == 0, "hmFromTod: 2400 -> 0:00")
    h, m = time.hmFromTod(659.06); ok(h == 6 and m == 35, "hmFromTod: 659.06 -> 6:35 (logged in game as 6:35:26)")
end

print(("time_test: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
