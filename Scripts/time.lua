-- The in-game time (clock story 2): read it from the live Ultra Dynamic Sky, format it like the Journal map.
--
--   time.read()            -> hour, minute | nil, reason   game thread; re-finds the sky on every call
--   time.format(h, m, n)   -> "HH:MM"                       minute rounded down to a multiple of n
--   time.boundary(h, m, n) -> integer                       changes exactly when format's text changes
--   time.slot(h, m, n)     -> slot, perDay                  the boundary's position in the day, 0..perDay-1
--   time.shouldShow(last, slot, perDay) -> boolean          show this slot? (holds back a 1-2 slot step back)
--   time.readDaylight()    -> tod, dawn, dusk | nil, reason game thread; the sky's Time of Day, Dawn Time, Dusk Time (daylight mode)
--   time.readStopped()     -> why | nil                     game thread; why the sky's time doesn't move in a started match
--   time.readRate()        -> table                         game thread; the sky's settings its time's rate comes from
--   time.forget()                                           drop the remembered paths (after a map change)
--   time.takeNote()        -> message, level | nil          the once-per-sky conversion check's result, to log
--   time.useHandles(ref, deref, free)                       keep the sky as a core weak handle instead of a path
--
-- The sky (Ultra_Dynamic_Sky_C) keeps `Time of Day` as a double, 0..2400, 100 units per hour; its own
-- `Time Of Day to H/M/S` turns that into hour/minute/second (Time % 2400, so hours are 0..23); hmFromTod below does
-- the same in Lua, checked against the function once per sky. The Journal map
-- (MapWidget_C.GetText_0) formats the same conversion (via the sky's Get DateTime) as zero-padded HH:MM.
-- Clients read their own replicated copy; nothing here sends anything or reads anything from another player.
--
-- No UObject is kept between calls (AGENTS.md): only the sky's path and, with core, a weak handle to it, re-found
-- each call; FindFirstOf (a scan, about 120 us) only when that no longer resolves or after a map change. The game
-- state (for readStopped) is kept the same way.
local daylight = require("daylight")
local M = {}

local SKY_CLASS = "Ultra_Dynamic_Sky_C"
local STATE_CLASS = "BP_FirstPersonGameState_C"
local TOD = "Time of Day"
local TO_HMS = "Time Of Day to H/M/S"

-- One per remembered actor: its class, the full path of the last live one (a string, never the object) and, with core,
-- a weak handle to it.
local skyRef = { class = SKY_CLASS }
local stateRef = { class = STATE_CLASS }

-- ---------------------------------------------------------------- pure logic

local function checkArgs(fn, h, m, n)
    if type(h) ~= "number" or h ~= h or h == math.huge or h == -math.huge then error("time." .. fn .. ": hour must be a finite number, got " .. tostring(h), 3) end
    if type(m) ~= "number" or m ~= m or m == math.huge or m == -math.huge then error("time." .. fn .. ": minute must be a finite number, got " .. tostring(m), 3) end
    if math.type(n) ~= "integer" or n < 1 or n > 60 then error("time." .. fn .. ": n must be an integer from 1 to 60, got " .. tostring(n), 3) end
end

-- Minute of the day, 0..1439: hours of 24 or more (and negative ones) wrap; a minute of 60 carries into the hour.
local function minuteOfDay(h, m)
    local total = math.floor(h) * 60 + math.floor(m)
    return total % 1440
end

-- The shown minute of the day: the minute rounded down to a multiple of n within its hour (10:07 with n = 5 is 10:05;
-- n = 60 gives whole hours). Rounding is always down, like a clock face.
local function shownMinuteOfDay(h, m, n)
    local t = minuteOfDay(h, m)
    local hh, mm = t // 60, t % 60
    return hh * 60 + mm - mm % n
end

function M.format(h, m, n)
    checkArgs("format", h, m, n)
    local t = shownMinuteOfDay(h, m, n)
    return string.format("%02d:%02d", t // 60, t % 60)
end

-- The key of the shown text: equal for two times exactly when format gives the same text. For every n that divides
-- 60 (1, 5, 15, ...) it changes at the same moments as (h*60 + m) // n.
function M.boundary(h, m, n)
    checkArgs("boundary", h, m, n)
    return shownMinuteOfDay(h, m, n)
end

-- The boundary's position in the day: 0, 1, 2, ... in steps of one shown value, and how many there are a day
-- (perDay). For an n that divides 60 the slot is the minute of the day // n and perDay is 1440 // n; for any other n
-- each hour has ceil(60 / n) values (n = 7: :00, :07, ... :56), so the slots stay consecutive across the hour.
function M.slot(h, m, n)
    checkArgs("slot", h, m, n)
    local t = shownMinuteOfDay(h, m, n)
    local perHour = (60 + n - 1) // n
    return (t // 60) * perHour + (t % 60) // n, 24 * perHour
end

-- How far back a new slot may be and still be held back (clock story 5): on a client the sky's once-a-second
-- replication snaps Time of Day to the host's value with no smoothing, which can step it back by well under a game
-- minute, so a 1 or 2 slot step back would show a time that goes backwards for a moment. A larger step back (the
-- 23:59 -> 00:00 wrap is a step forward; the host setting the time back) shows at once.
local HOLD_BACK = 2

-- shouldShow(last, slot, perDay) -> boolean: true when nothing is shown yet (last nil), or the slot is ahead of last
-- (counted around the day, so the midnight wrap is ahead), or it is more than HOLD_BACK slots behind; false for the
-- same slot and for a step back of 1 or 2 slots.
function M.shouldShow(last, slot, perDay)
    if math.type(perDay) ~= "integer" or perDay <= 2 * HOLD_BACK then error("time.shouldShow: perDay must be an integer above " .. 2 * HOLD_BACK .. ", got " .. tostring(perDay), 2) end
    if math.type(slot) ~= "integer" or slot < 0 or slot >= perDay then error("time.shouldShow: slot must be an integer from 0 to perDay - 1, got " .. tostring(slot), 2) end
    if last == nil then return true end
    if math.type(last) ~= "integer" or last < 0 or last >= perDay then error("time.shouldShow: last must be nil or an integer from 0 to perDay - 1, got " .. tostring(last), 2) end
    local ahead = (slot - last) % perDay
    if ahead == 0 then return false end
    return perDay - ahead > HOLD_BACK
end

-- ---------------------------------------------------------------- the one game call

local function isValidOf(o) return o:IsValid() end -- no closure per call: a tick allocates as little as possible
local function valid(o)
    if o == nil then return false end
    local ok, v = pcall(isValidOf, o)
    return ok and v == true
end

local function pathOf(o)
    return (o:GetFullName():gsub("^%S+ ", ""))
end

-- The first number UE4SS wrote into an out-parameter table (it stores it under the parameter's name).
local function outNumber(t)
    for _, v in pairs(t) do
        if type(v) == "number" then return v end
    end
    return nil
end

-- With core's weak handles (useHandles), an actor is kept as a handle and re-found with one native Deref (about
-- 5 us on V8.1.2) instead of StaticFindObject by path plus IsValid; without them (unit tests), by path.
local H -- { ref, deref, free } from core, or nil

local function dropHandle(r)
    if r.handle and H then pcall(H.free, r.handle) end
    r.handle = nil
end

local function find(r)
    if H and r.handle then
        local okD, o = pcall(H.deref, r.handle)
        if okD and o ~= nil then return o end
        dropHandle(r)
        r.path = nil
    elseif r.path and not H then
        local o = StaticFindObject(r.path)
        if valid(o) then return o end
        r.path = nil
    end
    local o = FindFirstOf(r.class)
    if not valid(o) then return nil end
    local p = pathOf(o)
    if p:find("Default__", 1, true) then return nil end
    r.path = p
    if H then
        local okR, h = pcall(H.ref, o)
        if okR then r.handle = h end
    end
    return o
end
local function findSky() return find(skyRef) end

-- useHandles(ref, deref, free): core's weak-handle functions (core.ref, core.deref, core.free).
function M.useHandles(ref, deref, free)
    dropHandle(skyRef)
    dropHandle(stateRef)
    H = { ref = ref, deref = deref, free = free }
end

-- The sky's own conversion, done in Lua: the decompiled `Time Of Day to H/M/S` is Time % 2400, / 100, floor for the
-- hour, the fraction * 60, floor for the minute; the same IEEE double operations give the same result. Calling the
-- Blueprint function costs about 100 us a second (measured on V8.1.2: looking it up by name dominates), reading the
-- property about 9 us, so the clock converts in Lua and checks that against the function once per sky.
function M.hmFromTod(tod)
    local x = (tod % 2400) / 100
    local h = math.floor(x)
    return h, math.floor((x - h) * 60)
end

local function viaFunction(sky, tod)
    local fn = sky[TO_HMS]
    if fn == nil then return nil, "'" .. TO_HMS .. "' is missing on " .. SKY_CLASS end
    local oh, om, os_, of = {}, {}, {}, {}
    fn(sky, tod, oh, om, os_, of)
    local h, m = outNumber(oh), outNumber(om)
    if h == nil or m == nil then
        return nil, string.format("'%s' returned no hour/minute (hour=%s minute=%s)", TO_HMS, tostring(h), tostring(m))
    end
    return math.floor(h), math.floor(m)
end

local verifiedPath        -- the sky whose Lua conversion was checked against its function
local useFunction = false -- set for the rest of the session once the two ever disagree
local note, noteLevel     -- what the last check found, for the caller to log once (takeNote)

local function readRaw()
    local sky = findSky()
    if not sky then return nil, "no sky" end
    local tod = sky[TOD]
    if type(tod) ~= "number" then return nil, "'" .. TOD .. "' is not a number (" .. type(tod) .. ")" end
    if useFunction then return viaFunction(sky, tod) end
    local h, m = M.hmFromTod(tod)
    if verifiedPath ~= skyRef.path then
        verifiedPath = skyRef.path
        local okF, fh, fm = pcall(viaFunction, sky, tod)
        if not okF or fh == nil then
            note, noteLevel = string.format("could not check the conversion against '%s' (%s); using Lua's", TO_HMS,
                tostring(okF and fm or fh):match("^[^\n]*")), "warn"
        elseif fh ~= h or fm ~= m then
            useFunction = true
            note, noteLevel = string.format("Lua's conversion of %.4f gave %d:%02d, '%s' %d:%02d; using the sky's function from now on",
                tod, h, m, TO_HMS, fh, fm), "warn"
            return fh, fm
        else
            note, noteLevel = string.format("VERIFY %.4f -> %02d:%02d, the same as '%s'", tod, h, m, TO_HMS), "info"
        end
    end
    return h, m
end

-- takeNote() -> message, level ("info" | "warn") | nil: what the last conversion check found, once.
function M.takeNote()
    local n, l = note, noteLevel
    note, noteLevel = nil, nil
    return n, l
end

-- read() -> hour, minute | nil, reason. Never raises: an engine error comes back as nil, "read failed: ...".
-- reason is "no sky" when no Ultra_Dynamic_Sky_C is live (loading; the main menu has its own sky).
function M.read()
    local ok, h, m = pcall(readRaw)
    if not ok then
        skyRef.path = nil
        return nil, "read failed: " .. tostring(h):match("^[^\n]*")
    end
    return h, m
end

-- readDaylight() -> tod, dawn, dusk | nil, reason (daylight story 1). Read the same guarded way as read(): the sky is
-- re-found each call, each property must be a number (the range and the dawn/dusk relation are daylight.check's), and
-- nothing raises. reason is "no sky" when none is live.
local DAWN, DUSK = "Dawn Time", "Dusk Time"
local function readDaylightRaw()
    local sky = findSky()
    if not sky then return nil, "no sky" end
    local tod, dawn, dusk = sky[TOD], sky[DAWN], sky[DUSK]
    if type(tod) ~= "number" or tod ~= tod or tod == math.huge or tod == -math.huge then return nil, "'" .. TOD .. "' is not a finite number (" .. tostring(tod) .. ")" end
    if type(dawn) ~= "number" then return nil, "'" .. DAWN .. "' is not a number (" .. type(dawn) .. ")" end
    if type(dusk) ~= "number" then return nil, "'" .. DUSK .. "' is not a number (" .. type(dusk) .. ")" end
    return tod, dawn, dusk
end

function M.readDaylight()
    local ok, a, b, c = pcall(readDaylightRaw)
    if not ok then
        skyRef.path = nil
        return nil, "read failed: " .. tostring(a):match("^[^\n]*")
    end
    return a, b, c
end

-- readRate() -> { animate, speed, system, simulate, dayLength, nightLength } (daylight story 2): the sky's 'Animate Time
-- of Day', 'Time Speed', 'Use System Time', 'Simulate Real Sun', 'Day Length' and 'Night Length', as read (daylight.lua
-- judges types and ranges). Empty when there is no sky or a read throws. Never raises.
local function readRateRaw()
    local sky = findSky()
    if not sky then return {} end
    return { animate = sky["Animate Time of Day"], speed = sky["Time Speed"], system = sky["Use System Time"],
             simulate = sky["Simulate Real Sun"], dayLength = sky["Day Length"], nightLength = sky["Night Length"] }
end

function M.readRate()
    local ok, t = pcall(readRateRaw)
    if not ok then
        skyRef.path = nil
        return {}
    end
    return t
end

-- readStopped() -> why | nil: why the sky's time doesn't move although the match has started, or nil when it moves,
-- the match hasn't started (a placed sky isn't animated until then, so the lobby looks stopped) or anything is unknown.
-- The game state is looked up only when the sky looks stopped. Never raises.
local function readStoppedRaw()
    local sky = findSky()
    if not sky then return nil end
    local stopped, why = daylight.stopped(sky["Animate Time of Day"], sky["Time Speed"], sky["Use System Time"])
    if not stopped then return nil end
    local state = find(stateRef)
    if not state or state["StartedGame?"] ~= true then return nil end
    return why
end

function M.readStopped()
    local ok, why = pcall(readStoppedRaw)
    if not ok then
        skyRef.path, stateRef.path = nil, nil
        return nil
    end
    return why
end

function M.forget() -- a new world: find its sky and game state and check the sky again
    dropHandle(skyRef)
    dropHandle(stateRef)
    skyRef.path, stateRef.path, verifiedPath = nil, nil, nil
end

-- Diagnostics (tests, debug lines): the remembered sky path or nil.
function M.skyPath() return skyRef.path end

return M
