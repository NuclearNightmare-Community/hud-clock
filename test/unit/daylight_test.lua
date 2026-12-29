-- Unit tests for Scripts/daylight.lua (daylight story 1): is-day, minutes until the next change, the midnight wrap,
-- dawn > dusk, equal and unusable values, formatting. No game needed:  texlua test/unit/daylight_test.lua
local ROOT = (arg and arg[0] or ""):match("^(.*)[/\\]test[/\\]unit[/\\][^/\\]+$") or "."
package.path = ROOT .. "/Scripts/?.lua;" .. package.path
local D = require("daylight")

local passed, failed = 0, 0
local function ok(cond, name, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")) end
end
local function eq(got, want, name) ok(got == want, name, "got " .. tostring(got) .. ", want " .. tostring(want)) end
local function raises(fn, text, name)
    local okP, err = pcall(fn)
    ok(not okP and tostring(err):find(text, 1, true) ~= nil, name, okP and "did not raise" or err)
end

-- is-day: dawn 600 (06:00), dusk 1800 (18:00)
eq(D.isDay(1500, 600, 1800), true, "isDay: afternoon")
eq(D.isDay(600, 600, 1800), true, "isDay: dawn itself is day")
eq(D.isDay(1799.9, 600, 1800), true, "isDay: just before dusk")
eq(D.isDay(1800, 600, 1800), false, "isDay: dusk itself is night")
eq(D.isDay(2300, 600, 1800), false, "isDay: before midnight")
eq(D.isDay(0, 600, 1800), false, "isDay: midnight")
eq(D.isDay(599.9, 600, 1800), false, "isDay: just before dawn")
eq(D.isDay(2400, 600, 1800), false, "isDay: 2400 is midnight")
eq(D.isDay(1500 + 2400, 600, 1800), true, "isDay: Time of Day above 2400 wraps")
-- dawn > dusk: the day wraps midnight
eq(D.isDay(2000, 1800, 600), true, "wrapped day: evening")
eq(D.isDay(300, 1800, 600), true, "wrapped day: after midnight")
eq(D.isDay(1000, 1800, 600), false, "wrapped day: midday is night")
eq(D.isDay(1800, 1800, 600), true, "wrapped day: dawn itself")
eq(D.isDay(600, 1800, 600), false, "wrapped day: dusk itself")

-- minutes until the next change
eq(D.minutesUntilChange(1500, 600, 1800), 180, "until dusk: 300 units = 3:00")
eq(D.minutesUntilChange(1700, 600, 1800), 60, "until dusk: 100 units = 1:00")
eq(D.minutesUntilChange(2100, 600, 1800), 540, "night before midnight: 900 units to dawn = 9:00")
eq(D.minutesUntilChange(300, 600, 1800), 180, "night after midnight: 3:00")
eq(D.minutesUntilChange(0, 600, 1800), 360, "midnight: 6:00 to dawn")
eq(D.minutesUntilChange(1800, 600, 1800), 720, "at dusk (night): 1200 units to dawn = 12:00")
eq(D.minutesUntilChange(600, 600, 1800), 720, "at dawn (day): 12:00 to dusk")
eq(D.minutesUntilChange(1799.9, 600, 1800), 1, "a partial minute counts as one: 0:01 until the flip")
eq(D.minutesUntilChange(1799.99, 600, 1800), 1, "never 0:00 while still day")
eq(D.minutesUntilChange(599.9, 600, 1800), 1, "night just before dawn: 0:01")
eq(D.minutesUntilChange(1790, 600, 1800), 6, "10 units = 6 minutes exactly")
-- the wrap: just after the flip the countdown is the long way round
ok(D.minutesUntilChange(1800, 600, 1800) > D.minutesUntilChange(1799.9, 600, 1800), "the countdown wraps up after the flip")
-- dawn > dusk
eq(D.minutesUntilChange(2000, 1800, 600), 600, "wrapped day: 1000 units to dusk = 10:00")
eq(D.minutesUntilChange(1000, 1800, 600), 480, "wrapped day, night: 800 units to dawn = 8:00")
eq(D.minutesUntilChange(300, 1800, 600), 180, "wrapped day, after midnight: 300 units to dusk")
-- Time of Day above 2400 and a double that isn't exact
eq(D.minutesUntilChange(1500 + 2400, 600, 1800), 180, "Time of Day above 2400 wraps")
eq(D.minutesUntilChange(1500.0000000001, 600, 1800), 180, "floating-point noise doesn't add a minute")

-- dusk at 2400 (midnight): day from dawn to midnight
eq(D.isDay(2000, 600, 2400), true, "dusk 2400: evening is day")
eq(D.isDay(0, 600, 2400), false, "dusk 2400: midnight is night")
eq(D.minutesUntilChange(2000, 600, 2400), 240, "dusk 2400: 400 units = 4:00 to midnight")
eq(D.minutesUntilChange(300, 600, 2400), 180, "dusk 2400, night: 300 units to dawn")

-- format
eq(D.format(0), "0:00", "format 0")
eq(D.format(5), "0:05", "format 5")
eq(D.format(100), "1:40", "format 100 = 1:40")
eq(D.format(1440), "24:00", "format 1440")
raises(function() D.format(-1) end, "non-negative integer", "format rejects negative")
raises(function() D.format(1.5) end, "non-negative integer", "format rejects a float")
raises(function() D.format("5") end, "non-negative integer", "format rejects a string")

-- stopped: Animate Time of Day, Time Speed, Use System Time
eq(D.stopped(true, 1.0, false), false, "stopped: animated and moving")
eq(D.stopped(false, 1.0, false), true, "stopped: animate off")
eq(select(2, D.stopped(false, 1.0, false)), "'Animate Time of Day' is false", "stopped: animate off says so")
eq(D.stopped(true, 0, false), true, "stopped: speed 0")
eq(D.stopped(true, 0.0, false), true, "stopped: speed 0.0")
eq(select(2, D.stopped(true, 0, false)), "'Time Speed' is 0", "stopped: speed 0 says so")
eq(D.stopped(true, 0.5, false), false, "stopped: the slowest lobby speed moves")
eq(D.stopped(false, 0, true), false, "stopped: system time is never stopped")
for i, v in ipairs({ { nil, 0, false }, { "false", 1, false }, { 0, 1, false }, { false, nil, false }, { true, "0", false },
                     { false, 1, nil }, { false, 1, 0 }, { true, false, false }, { true, 0 / 0, false } }) do
    eq(D.stopped(v[1], v[2], v[3]), false, "stopped: unknown values are not stopped (" .. i .. ")")
end

-- check: unusable values
eq(D.check(600, 1800), true, "check: usable")
eq(D.check(1800, 600), true, "check: dawn > dusk is usable")
eq((D.check(nil, 1800)), nil, "check: dawn missing")
eq((D.check(600, nil)), nil, "check: dusk missing")
eq((D.check(0 / 0, 1800)), nil, "check: NaN dawn")
eq((D.check(600, math.huge)), nil, "check: infinite dusk")
eq((D.check(-1, 1800)), nil, "check: negative dawn")
eq(D.check(600, 2400), true, "check: dusk 2400 is midnight and usable")
eq((D.check(600, 2401)), nil, "check: dusk above 2400")
eq((D.check(0, 2400)), nil, "check: 0 and 2400 are the same moment")
eq((D.check("600", 1800)), nil, "check: a string")
local _, why = D.check(900, 900)
ok(why and why:find("both 900", 1, true), "check: equal values say so", why)
eq(D.check(0, 1200), true, "check: dawn 0 is fine")
raises(function() D.isDay(1000, 900, 900) end, "both 900", "isDay raises on equal values")
raises(function() D.isDay(0 / 0, 600, 1800) end, "Time of Day must be a finite number", "isDay raises on a NaN time")
raises(function() D.minutesUntilChange(1000, nil, 1800) end, "Dawn Time", "minutesUntilChange raises on a missing dawn")

-- ---------------------------------------------------------------- real time (daylight story 2)
local function near(got, want, name) ok(type(got) == "number" and math.abs(got - want) < 1e-9, name, "got " .. tostring(got) .. ", want " .. tostring(want)) end
local function skyOf(over)
    local s = { speed = 1.0, dayLength = 10, nightLength = 10, system = false, simulate = false }
    for k, v in pairs(over or {}) do s[k] = v end
    return s
end
near(D.rate(600, 1800, true, skyOf()), 2, "rate: stock sky by day, 2 units a second")
near(D.rate(600, 1800, false, skyOf()), 2, "rate: stock sky by night")
near(D.rate(600, 1800, true, skyOf{ speed = 1.5 }), 3, "rate: Fast")
near(D.rate(600, 1800, true, skyOf{ speed = 0.5 }), 1, "rate: Long")
near(D.rate(600, 1800, true, skyOf{ dayLength = 20 }), 1, "M4: a day twice as long runs half as fast")
near(D.rate(600, 1800, false, skyOf{ dayLength = 20 }), 2, "M4: the night keeps its own rate")
near(D.rate(400, 2000, true, skyOf()), 1600 / 600, "rate: a longer day half")
near(D.rate(400, 2000, false, skyOf()), 800 / 600, "rate: the shorter night half")
near(D.rate(1800, 600, true, skyOf()), 2, "rate: a day that wraps midnight")
near(D.rate(600, 2400, true, skyOf()), 3, "rate: dusk at 2400")
for i, over in ipairs{ { dayLength = 0 }, { dayLength = -1 }, { dayLength = 0 / 0 }, { dayLength = "10" }, { dayLength = math.huge },
                       { speed = 0 }, { speed = -1 }, { speed = 0 / 0 }, { speed = {} }, { system = true }, { simulate = true } } do
    eq(D.rate(600, 1800, true, skyOf(over)), nil, "M7: no computed rate (" .. i .. ")")
end
for _, k in ipairs{ "speed", "dayLength", "system", "simulate" } do
    local s = skyOf(); s[k] = nil
    eq(D.rate(600, 1800, true, s), nil, "M7: unreadable " .. k)
end
eq(D.rate(600, 1800, true, {}), nil, "M7: nothing readable")

local function left(tod, rate) return D.formatSeconds(D.secondsUntilChange(tod, 600, 1800, rate)) end
eq(left(1400, 2), "3:20", "M1: day")
eq(left(2300, 2), "5:50", "M2: night, around midnight")
eq(left(1799.9, 2), "0:01", "M3: just before the flip")
eq(left(1799.999999, 2), "0:01", "M3: never 0:00")
eq(left(1800, 2), "10:00", "M3: at the flip, the whole night")
eq(left(600, 2), "10:00", "at dawn: the whole day")
eq(left(1400.0000000001, 2), "3:20", "floating-point noise doesn't add a second")
ok(math.type(D.secondsUntilChange(600, 600, 1800, 1e-300)) == "integer", "a rate next to nothing still gives an integer")
raises(function() D.secondsUntilChange(1000, 600, 1800, 0) end, "above 0", "secondsUntilChange rejects a rate of 0")
raises(function() D.secondsUntilChange(1000, 600, 1800, 0 / 0) end, "above 0", "secondsUntilChange rejects NaN")
eq(D.formatSeconds(0), "0:00", "formatSeconds 0")
eq(D.formatSeconds(5), "0:05", "formatSeconds 5")
eq(D.formatSeconds(3725), "62:05", "formatSeconds over an hour stays minutes")
raises(function() D.formatSeconds(1.5) end, "non-negative integer", "formatSeconds rejects a float")

local function pick(c, m) local r, d = D.pickRate(c, m) return tostring(r) .. " " .. tostring(d) end
eq(pick(2, nil), "2 false", "pickRate: computed alone")
eq(pick(nil, 3), "3 false", "pickRate: measured alone")
eq(pick(nil, nil), "nil false", "pickRate: neither")
eq(pick(2, 2.09), "2 false", "pickRate: within 5% the computed one")
eq(pick(2, 1.91), "2 false", "pickRate: within 5% below")
eq(pick(2, 2.2), "2.2 true", "M8: over 5% the measured one")
eq(pick(2, 1.8), "1.8 true", "M8: under 5% the measured one")

-- the tracker: a sky at `rate` units a second sampled every `dt` s from time t for `n` samples.
local function sky(rate, tod) return { t = 100, tod = tod or 700, rate = rate, day = true, computed = rate, tr = D.newTracker() } end
local function run(s, seconds, dt)
    dt = dt or 0.25
    local m, stuck, firsts, firstAt = nil, false, 0, nil
    local start = s.t
    for _ = 1, math.floor(seconds / dt + 0.5) do
        s.t = s.t + dt
        s.tod = (s.tod + s.rate * dt) % 2400
        local first
        m, stuck, first = s.tr:sample(s.t, s.tod, s.day, s.computed)
        if first then firsts = firsts + 1; firstAt = firstAt or (s.t - start) end
    end
    return m, stuck, firsts, firstAt
end
do
    local s = sky(2)
    local m, stuck, firsts, at = run(s, 11.75)
    eq(m, nil, "tracker: nothing before 2 s ignored and 10 s of samples")
    eq(stuck, false, "tracker: a moving sky isn't stuck")
    m, _, firsts, at = run(s, 1)
    near(m, 2, "tracker: the rate after 12 s")
    eq(firsts, 1, "tracker: first offered once")
    local _, _, again = run(s, 60)
    eq(again, 0, "tracker: not offered as first again in the same window")
    ok(#s.tr.times <= 121, "tracker: the window stays at 30 s", #s.tr.times)
    near(run(s, 1), 2, "tracker: still 2 after 70 s")
    s.tod = 2399; s.rate = 2
    run(s, 1) -- a jump
    near(run(s, 40), 2, "tracker: the wrap at 2400 is a normal step")
end
do -- M9: each restart
    local function fresh() local s = sky(2) near(run(s, 20), 2, "tracker: measured before the restart") return s end
    local function restarts(s, name)
        eq(run(s, 0.25), nil, "M9 " .. name .. ": the window restarts")
        eq(run(s, 11.5), nil, "M9 " .. name .. ": 2 s ignored, then 10 s")
        near(run(s, 0.5), s.rate, "M9 " .. name .. ": measured again, unskewed")
    end
    local s = fresh(); s.tod = s.tod + 100; restarts(s, "forward jump")
    s = fresh(); s.tod = s.tod + 4; restarts(s, "small forward jump")
    s = fresh(); s.tod = s.tod - 50; restarts(s, "backward step")
    s = fresh(); s.day = false; restarts(s, "day/night change")
    s = fresh(); s.rate, s.computed = 1, 1; restarts(s, "computed rate change")
    s = fresh(); s.t = s.t + 3; restarts(s, "sample gap")
    s = fresh(); s.tod = s.tod - 0.9
    near(run(s, 0.25), (36 - 0.9) / 18, "a step back under 1 unit (client snap) keeps the window")
end
do -- a client's snap grows with the sky's speed: 1.5 units at 3 units a second keeps the window
    local s = sky(3)
    near(run(s, 20), 3, "tracker: measured at Fast before the snap")
    s.tod = s.tod - 1.5 - 0.75 -- the next sample lands 1.5 units behind this one
    near(run(s, 0.25), (54 - 1.5 - 0.75) / 18, "a 1.5 unit step back at 3 units a second keeps the window")
end
do -- the sky faster than its settings: still measured (one sample later)
    local s = sky(20); s.computed = 2
    near(run(s, 20), 20, "tracker: a rate far above the settings' is measured")
    s = sky(2); s.computed = nil
    near(run(s, 20), 2, "tracker: measured without a computed rate (M7)")
    s = sky(2 / 72); s.computed = nil
    near(run(s, 20), 2 / 72, "tracker: system time's slow rate is measured")
end
do -- M6: not advancing
    local s = sky(2)
    run(s, 20)
    s.rate = 0
    local m, stuck = run(s, 1.75)
    eq(stuck, false, "M6: under 2 s unchanged is not stuck")
    m, stuck = run(s, 0.25)
    eq(stuck, true, "M6: unchanged 2 s")
    eq(m, nil, "M6: no rate while stuck")
    s.rate = 2
    m, stuck = run(s, 0.25)
    eq(stuck, false, "M6: moving again at once")
    eq(run(s, 11.5), nil, "M6: the flat part isn't in the window")
    near(run(s, 0.5), 2, "M6: measured again")
    s.tr:reset()
    eq(run(s, 11), nil, "reset forgets the window")
end

print(string.format("daylight_test: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
