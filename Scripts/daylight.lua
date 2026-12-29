-- Daylight mode (daylight story 1): pure functions, no game calls. The sky's day runs on the same 0..2400 scale as
-- `Time of Day` (100 units an hour): it is day from Dawn Time up to, not including, Dusk Time, and night otherwise.
--
--   daylight.check(dawn, dusk)                   -> true | nil, reason  are the two values usable (finite, 0 to 2400, different)
--   daylight.isDay(tod, dawn, dusk)              -> boolean             dawn <= tod < dusk, or around midnight when dawn > dusk
--   daylight.minutesUntilChange(tod, dawn, dusk) -> integer             game minutes to the next dusk (by day) or dawn (by night), 1..1440
--   daylight.format(minutes)                     -> "H:MM"
--   daylight.stopped(animate, speed, system)     -> false | true, why   the sky's flags say its time doesn't move
-- Real-time mode (daylight story 2):
--   daylight.rate(dawn, dusk, day, sky)          -> units per real second | nil, from the sky's settings
--   daylight.secondsUntilChange(tod, dawn, dusk, rate) -> integer      real seconds to the next dusk or dawn, 1 or more
--   daylight.formatSeconds(seconds)              -> "M:SS"
--   daylight.pickRate(computed, measured)        -> rate | nil, differs  measured wins when more than 5% off
--   daylight.newTracker()                        -> tracker             the measured rate and "not advancing"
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

-- Time of Day units from tod to the next dusk (by day) or dawn (by night), in (0, 2400].
local function unitsUntilChange(tod, dawn, dusk)
    local t = tod % DAY
    dawn, dusk = dawn % DAY, dusk % DAY
    local target = dayAt(t, dawn, dusk) and dusk or dawn
    local units = (target - t) % DAY -- the target itself is never the current state, so 0 < units < 2400
    if units == 0 then units = DAY end
    return units
end

function M.minutesUntilChange(tod, dawn, dusk)
    checked("minutesUntilChange", tod, dawn, dusk)
    return math.max(1, math.ceil(unitsUntilChange(tod, dawn, dusk) * 6 / 10 - 1e-9))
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

-- ---------------------------------------------------------------- real time (daylight story 2)

local function positive(x) return finite(x) and x > 0 end

-- rate(dawn, dusk, day, sky): the Time of Day units a real second, by the sky's own formula (decompiled
-- Ultra_Dynamic_Sky_C): Time Speed / 60 * span / length, where span is the units of the current half (Dawn to Dusk by
-- day, the rest by night) and length that half's Day Length or Night Length in real minutes. dawn and dusk must have
-- passed check. sky = { speed, dayLength, nightLength, system ('Use System Time'), simulate ('Simulate Real Sun') }.
-- nil when a length or the speed isn't a finite number above 0, or either flag isn't false (then the sky's time
-- doesn't follow these settings, or it can't be told).
function M.rate(dawn, dusk, day, sky)
    if sky.system ~= false or sky.simulate ~= false then return nil end
    local length = sky.nightLength
    if day then length = sky.dayLength end
    if not positive(length) or not positive(sky.speed) then return nil end
    local span = (dusk - dawn) % DAY
    if not day then span = DAY - span end
    local r = sky.speed / 60 * span / length
    if positive(r) then return r end
    return nil
end

-- secondsUntilChange(tod, dawn, dusk, rate): rounded up, so it reads 0:01 until the flip and never 0:00.
function M.secondsUntilChange(tod, dawn, dusk, rate)
    checked("secondsUntilChange", tod, dawn, dusk)
    if not positive(rate) then error("daylight.secondsUntilChange: rate must be a finite number above 0, got " .. tostring(rate), 2) end
    local s = unitsUntilChange(tod, dawn, dusk) / rate
    -- A rate next to nothing gives a number no integer holds: capped (99999 minutes).
    return math.max(1, math.ceil(math.min(s, 5999999) - 1e-9))
end

function M.formatSeconds(seconds)
    if math.type(seconds) ~= "integer" or seconds < 0 then error("daylight.formatSeconds: seconds must be a non-negative integer, got " .. tostring(seconds), 2) end
    return string.format("%d:%02d", seconds // 60, seconds % 60)
end

-- pickRate(computed, measured): the computed rate (exact), unless the measured one is more than 5% off it.
local AGREE = 0.05
function M.pickRate(computed, measured)
    if computed and measured and math.abs(measured - computed) > AGREE * computed then return measured, true end
    return computed or measured, false
end

-- The tracker measures how fast Time of Day really moves, from samples a few times a second.
local WINDOW = 30     -- seconds of samples the rate is taken over
local MIN_SPAN = 10   -- seconds of samples before a rate is offered
local SETTLE = 2      -- seconds ignored after a restart (the sky caches its rate up to 1.5 s)
local MAX_GAP = 2     -- seconds between two samples before the window restarts
local STUCK = 2       -- seconds of an unchanged Time of Day before the sky counts as not advancing
-- Time of Day may step back (a client's replication snap) this far without a restart: what the computed rate covers in
-- BACK_SECONDS, since the snap grows with the sky's speed, and at least BACK units (also without a computed rate).
local BACK = 1
local BACK_SECONDS = 1

-- tracker:sample(now, tod, day, computed) -> measured | nil, stuck, first
--   now: a monotonic clock in seconds; tod: Time of Day; day: which half; computed: the rate from the settings or nil.
--   measured: units a second over the window, once it spans MIN_SPAN; stuck: Time of Day hasn't changed for STUCK
--   seconds; first: true the first time this window offers a rate.
-- The window restarts on a backward step over max(BACK, computed rate x BACK_SECONDS), a forward jump, a day/night change, a change of the computed rate,
-- a gap in the samples, and while stuck. tracker:reset() forgets everything (a new map, another mode, a stopped sky).
local Tracker = {}
Tracker.__index = Tracker

function M.newTracker()
    local t = setmetatable({}, Tracker)
    t:reset()
    return t
end

function Tracker:restart(now)
    self.from, self.times, self.units, self.offered = now + SETTLE, {}, {}, false
end

function Tracker:reset()
    self.at, self.tod, self.day, self.computed, self.changedAt, self.speed, self.total = nil, nil, nil, nil, nil, nil, 0
    self.from, self.times, self.units, self.offered = 0, {}, {}, false
end

function Tracker:sample(now, tod, day, computed)
    if not self.at then
        self.changedAt = now
        self:restart(now)
    else
        local dt = now - self.at
        local step = (tod - self.tod) % DAY
        if step > DAY / 2 then step = step - DAY end
        if step ~= 0 then self.changedAt = now end
        -- A jump: more than 3 times what the settings, or the step before, would move it (the step before so that a
        -- sky far faster than its settings is still measured, one sample later).
        local expected = math.max(computed or 0, self.speed or 0) * dt
        if dt > MAX_GAP or day ~= self.day or computed ~= self.computed or step < -math.max(BACK, (computed or 0) * BACK_SECONDS) or step > 3 * expected + 1 then
            self:restart(now)
        end
        if dt > 0 then self.speed = math.max(step, 0) / dt end
        self.total = self.total + step
    end
    self.at, self.tod, self.day, self.computed = now, tod, day, computed
    if now - self.changedAt >= STUCK - 1e-6 then
        self:restart(now)
        return nil, true, false
    end
    if now < self.from - 1e-6 then return nil, false, false end
    local times, units = self.times, self.units
    times[#times + 1], units[#units + 1] = now, self.total
    while now - times[1] > WINDOW do
        table.remove(times, 1)
        table.remove(units, 1)
    end
    local span = now - times[1]
    if span < MIN_SPAN - 1e-6 then return nil, false, false end
    local measured = (self.total - units[1]) / span
    if not positive(measured) then return nil, false, false end
    local first = not self.offered
    self.offered = true
    return measured, false, first
end

function M.format(minutes)
    if math.type(minutes) ~= "integer" or minutes < 0 then error("daylight.format: minutes must be a non-negative integer, got " .. tostring(minutes), 2) end
    return string.format("%d:%02d", minutes // 60, minutes % 60)
end

return M
