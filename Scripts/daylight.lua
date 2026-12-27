-- Daylight mode (daylight story 1): pure functions, no game calls. The sky's day runs on the same 0..2400 scale as
-- `Time of Day` (100 units an hour): it is day from Dawn Time up to, not including, Dusk Time, and night otherwise.
--
--   daylight.check(dawn, dusk)                   -> true | nil, reason  are the two values usable (finite, 0 to 2400, different)
--   daylight.isDay(tod, dawn, dusk)              -> boolean             dawn <= tod < dusk, or around midnight when dawn > dusk
--   daylight.minutesUntilChange(tod, dawn, dusk) -> integer             game minutes to the next dusk (by day) or dawn (by night), 1..1440
--   daylight.format(minutes)                     -> "H:MM"
--   daylight.stopped(animate, speed, system)     -> false | true, why   the sky's flags say its time doesn't move
--
-- Game minutes: 100 units an hour, so 1 unit = 0.6 game minute. A partial minute counts as a whole one (rounded up),
-- so the countdown reads 0:01 until the moment the icon flips and never shows 0:00.
local M = {}

local DAY = 2400

local function finite(x) return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge end

-- check(dawn, dusk): both finite numbers from 0 to 2400 (2400 is midnight, the same moment as 0), and different (equal
-- values leave no day or no night, so there is nothing to count down to).
function M.check(dawn, dusk)
    if not finite(dawn) then return nil, "'Dawn Time' is not a finite number (" .. tostring(dawn) .. ")" end
    if not finite(dusk) then return nil, "'Dusk Time' is not a finite number (" .. tostring(dusk) .. ")" end
    if dawn < 0 or dawn > DAY then return nil, "'Dawn Time' " .. tostring(dawn) .. " is outside 0..2400" end
    if dusk < 0 or dusk > DAY then return nil, "'Dusk Time' " .. tostring(dusk) .. " is outside 0..2400" end
    if dawn % DAY == dusk % DAY then return nil, "'Dawn Time' and 'Dusk Time' are both " .. tostring(dawn) end
    return true
end

local function checked(fn, tod, dawn, dusk)
    if not finite(tod) then error("daylight." .. fn .. ": Time of Day must be a finite number, got " .. tostring(tod), 3) end
    local okC, why = M.check(dawn, dusk)
    if not okC then error("daylight." .. fn .. ": " .. why, 3) end
end

local function dayAt(t, dawn, dusk)
    if dawn < dusk then return t >= dawn and t < dusk end
    return t >= dawn or t < dusk -- the day wraps midnight
end

function M.isDay(tod, dawn, dusk)
    checked("isDay", tod, dawn, dusk)
    return dayAt(tod % DAY, dawn % DAY, dusk % DAY)
end

function M.minutesUntilChange(tod, dawn, dusk)
    checked("minutesUntilChange", tod, dawn, dusk)
    local t = tod % DAY
    dawn, dusk = dawn % DAY, dusk % DAY
    local target = dayAt(t, dawn, dusk) and dusk or dawn
    local units = (target - t) % DAY -- the target itself is never the current state, so 0 < units < 2400
    if units == 0 then units = DAY end
    return math.max(1, math.ceil(units * 6 / 10 - 1e-9))
end

-- stopped(animate, speed, useSystemTime): the sky's 'Animate Time of Day', 'Time Speed' and 'Use System Time'. Stopped
-- when the sky doesn't follow the system clock and either isn't animated or has a speed of 0. A value that is missing
-- or of another type leaves it unknown, which is not stopped.
function M.stopped(animate, speed, useSystemTime)
    if type(animate) ~= "boolean" or type(speed) ~= "number" or useSystemTime ~= false then return false end
    if animate == false then return true, "'Animate Time of Day' is false" end
    if speed == 0 then return true, "'Time Speed' is 0" end
    return false
end

function M.format(minutes)
    if math.type(minutes) ~= "integer" or minutes < 0 then error("daylight.format: minutes must be a non-negative integer, got " .. tostring(minutes), 2) end
    return string.format("%d:%02d", minutes // 60, minutes % 60)
end

return M
