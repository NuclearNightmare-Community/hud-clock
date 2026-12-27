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

print(string.format("daylight_test: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
