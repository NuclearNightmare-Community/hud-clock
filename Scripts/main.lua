-- HudClock (spec-clock-v1): the in-game time as HH:MM in the HUD's top-right corner during a match.
-- Runs on Nucleus (core) through the dependent bootstrap (core's api-contract.md); uses only core's public API
-- (connect, core.ui.text, core.settings, core.log). Holds no UObject between ticks: the element handle, the last shown
-- boundary and the setting (AGENTS.md). Reads the time every 250 ms on the game thread (clock story 5: a game minute
-- lasts 0.55 real s at Fast, so a once-a-second read skipped minutes); changes the text only when the time crosses an
-- updateEvery boundary, and holds back a 1-2 boundary step back (a client's replication snap).
local CORE, ME = "Nucleus", "HudClock"
local NEED -- core's minimum version, read from the generated Scripts/need.lua (from mod.json dependsOn) once package.path is set below
local ELEMENT = "clock.time"
local ICON_ID = "clock.icon"
local BOX_ID = "clock.box"
-- The dark shadow behind the icon and the digits, so they read over a bright sky or snow (ticket 3). Core draws it in
-- the Nightmare theme only.
local SHADOW = { shadow = true }
local PLACE = { host = "hud", corner = "top-right" }
local TICK_MS = 250 -- under half the shortest game minute (0.55 s at Fast): every minute is read at every speed
-- Daylight mode: this many ticks in a row (10 s) with a stopped sky before the time is shown instead. It covers the gap
-- between the match starting and the sky starting (and a client's replication order) and short pauses.
local STOPPED_TICKS = 10000 // TICK_MS
local COST_EVERY = 240 -- ticks per DEBUG cost line: one a minute

local source = debug.getinfo(1, "S").source:gsub("^@", "")
local scriptDir = source:match("^(.*)[/\\]") or "."

-- ---------------------------------------------------------------- the dependent bootstrap (core's api-contract.md)
local mods = source:match("^(.*)[/\\][^/\\]+[/\\][Ss]cripts[/\\]") or "."
package.path = scriptDir .. "/?.lua;" .. package.path .. ";" .. mods .. "/" .. CORE .. "/Scripts/?.lua"
local ok, client = pcall(require, CORE:lower() .. ".client")
if not ok then print(("[%s] %s is not installed. %s will not run.\n"):format(ME, CORE, ME)) return end

local time = require("time")
local daylight = require("daylight")
NEED = require("need").need

-- ---------------------------------------------------------------- settings
-- updateEvery comes from Nucleus's settings service (core.settings, Nucleus 0.9.0): declared in mod.json, its value
-- kept by Nucleus in Mods/HudClock/settings.json (written by deploy.ps1 -UpdateEvery, later by the Mod Manager), read in
-- onReady and watched, so a change shows at the next tick (changeable "anytime").
local UPDATE_DEFAULT = 1
local function validEvery(n) return math.type(n) == "integer" and n >= 1 and n <= 60 end
-- Test-only flags from Scripts/dev.lua, which only deploy.ps1 -Test writes (git-ignored, never shipped). Read as text,
-- never run: "debug = true" turns on the DEBUG lines (SHOW per value, TICK cost), "profile = true" only the TICK cost
-- lines at info level (deploy.ps1 -Test -Scenario cost).
local function devFlags()
    local d = { debug = false, profile = false }
    local f = io.open(scriptDir .. "/dev.lua", "r")
    if not f then return d end
    local okR, text = pcall(f.read, f, 4096)
    pcall(f.close, f)
    text = okR and type(text) == "string" and text or ""
    d.debug = text:find("debug%s*=%s*true") ~= nil
    d.profile = text:find("profile%s*=%s*true") ~= nil
    return d
end
local settings = devFlags()

-- mode (daylight story 1): "Time" (the game time, as before), "Daylight" (the game time left until dusk or dawn, with
-- an icon of what is coming: a moon by day, a sun by night) or "RealTime" (story 2: the same in real minutes and
-- seconds). An enum setting in mod.json, read through core.settings like updateEvery, changeable anytime.
local MODE_DEFAULT = "Time"
local function validMode(v) return v == "Time" or v == "Daylight" or v == "RealTime" end
-- The icons (Icons/*.png in this mod's folder, shown by core's ui.image { file = ... }; core 0.33.0, feature
-- ui.image.file). Without that core feature the clock simply has no icon.
local ICON_BOUNDS = { minPx = 16, maxPx = 256 }
local ICON_FILE = { clock = "Icons/clock.png", sun = "Icons/sun.png", moon = "Icons/moon.png" }
local ICON_SIZE = 22
local HOLD_BACK = 2 -- daylight modes: a countdown that rises by this many minutes (RealTime: seconds) or fewer, in the same state, is held back
local PAUSED = " ||" -- RealTime: after the game-time countdown while the sky's time stands still

-- ---------------------------------------------------------------- the clock (clock story 3)
local function start(core)
    local log = core.log
    log.debugEnabled = settings.debug
    local ui = type(core.ui) == "table" and core.ui.text or nil
    if type(ui) ~= "table" then
        log.error("%s's UI helpers are not available. %s will not run.", CORE, ME)
        return
    end
    local cs = type(core.settings) == "table" and core.settings or nil
    local n = UPDATE_DEFAULT
    do
        local okS, v = pcall(function() return cs.get("updateEvery") end)
        if okS and validEvery(v) then n = v
        else log.warn("updateEvery could not be read from %s's settings (%s); using %d", CORE, okS and ("got " .. tostring(v)) or tostring(v), UPDATE_DEFAULT) end
    end
    local mode = MODE_DEFAULT
    do
        local okM, v = pcall(function() return cs.get("mode") end)
        if okM and validMode(v) then mode = v
        else log.warn("mode could not be read from %s's settings (%s); using %s", CORE, okM and ("got " .. tostring(v)) or tostring(v), MODE_DEFAULT) end
    end
    if core.ref and core.deref and core.free then time.useHandles(core.ref, core.deref, core.free) end

    -- With core's image support the clock is a horizontal panel, the icon then the text (place = { panel = box }); the
    -- panel has no background or padding, so the text looks as it did. Optional: any problem leaves the clock as before,
    -- the text alone in the corner (one WARN), never without its text.
    local img = type(core.ui.image) == "table" and core.ui.image or nil
    local pan = type(core.ui.panel) == "table" and core.ui.panel or nil
    local box, icon, iconKey, el
    if img and pan and type(core.has) == "function" and core.has("ui.image.file") then
        local okB, h = pcall(pan.create, { id = BOX_ID, place = PLACE, style = { background = "none", padding = "none" }, layout = "horizontal", gap = "tight" })
        if okB then
            box = h
            local okI, ih = pcall(img.create, { id = ICON_ID, place = { panel = box },
                image = { file = ICON_FILE.clock, minPx = ICON_BOUNDS.minPx, maxPx = ICON_BOUNDS.maxPx }, size = ICON_SIZE, style = SHADOW })
            if okI then icon, iconKey = ih, "clock"; pcall(img.setVisible, icon, false)
            else log.warn("could not create the icon (%s); the clock shows no icon", tostring(ih)) end
        else log.warn("could not create the icon's panel (%s); the clock shows no icon", tostring(h)) end
        if box and not icon then pcall(pan.remove, box); box = nil end
    else
        log.info("no icons: %s's ui.image.file is not available (needs Nucleus 0.33.0)", CORE)
    end
    local okC
    okC, el = pcall(ui.create, { id = ELEMENT, text = "", place = box and { panel = box } or PLACE, style = SHADOW })
    if not okC then
        if icon then pcall(img.remove, icon) end
        if box then pcall(pan.remove, box) end
        log.error("could not create the clock element: %s. %s will not run.", tostring(el), ME)
        return
    end
    ui.setVisible(el, false) -- hidden until there's a time to show
    local iconWarned = false -- a failing icon change is retried at the next change but logged once
    local function setIcon(key)
        if not icon or key == iconKey then return end
        local okS, err = pcall(img.set, icon, { image = { file = ICON_FILE[key], minPx = ICON_BOUNDS.minPx, maxPx = ICON_BOUNDS.maxPx } })
        if okS then iconKey = key
        else
            if not iconWarned then iconWarned = true; log.warn("could not set the %s icon (%s); retrying at the next change", key, tostring(err)) end
            iconKey = nil
        end
    end
    local function setShown(v)
        ui.setVisible(el, v)
        if icon then pcall(img.setVisible, icon, v) end
    end

    local lastKey      -- daylight mode: "day|night" and the text last shown; nil when something else was shown
    local lastDay, lastKind, lastValue -- daylight mode: the state, unit and countdown last shown (for the hold-back)
    local tracker = daylight.newTracker() -- RealTime: the measured rate of the sky's time
    local toldRate = false -- RealTime: the disagreement line was logged in this match
    local ticks = 0        -- counts the clock's ticks: the time source without core.clock
    local stoppedTicks = 0 -- daylight mode: ticks in a row with a stopped sky in a started match
    local last         -- the slot (time.slot) last shown; nil after a hide, so the next value shows at once
    local visible = false
    local warned, nWarned = {}, 0 -- reasons already logged: each read error once, at most 8 different ones
    local cost = { n = 0, sum = 0, max = 0, read = 0, set = 0, sets = 0, log = 0 } -- DEBUG timing, per COST_EVERY ticks
    local micros = type(core.clock) == "table" and core.clock.micros or nil

    local function hide(reason)
        setShown(false)
        last, lastKey = nil, nil -- so the next match shows its time immediately
        if visible then log.info("HIDDEN %s", reason) end
        visible = false
        if reason ~= "no sky" and not warned[reason] and nWarned < 8 then
            warned[reason], nWarned = true, nWarned + 1
            log.warn("time unreadable (%s); the clock is hidden until it reads again", reason)
        end
    end

    -- Timings only when they're logged: the whole tick with debug or profile, the split (read/set/log, four more
    -- clock reads a tick) only with debug, so profile measures the tick about as a normal install runs it.
    local total = micros and (settings.debug or settings.profile)
    local timing = micros and settings.debug
    -- RealTime (daylight story 2): the real seconds left until the change, or why the game time is shown instead:
    -- -> seconds | nil, paused. paused: the sky's time stands still (its flags, or Time of Day unchanged for 2 s).
    local function realSeconds(tod, dawn, dusk, day)
        local sky = time.readRate()
        if daylight.stopped(sky.animate, sky.speed, sky.system) then
            tracker:reset()
            return nil, true
        end
        local computed = daylight.rate(dawn, dusk, day, sky)
        local now = micros and micros() / 1e6 or ticks * TICK_MS / 1000
        local measured, stuck, first = tracker:sample(now, tod, day, computed)
        if stuck then return nil, true end
        if first then log.debug("RATE computed=%s measured=%.4f", computed and string.format("%.4f", computed) or "none", measured) end
        local rate, differs = daylight.pickRate(computed, measured)
        if differs and not toldRate then
            toldRate = true
            log.info("RATE the sky's time runs at %.4f units a second, its settings say %.4f; using the measured rate", measured, computed)
        end
        if not rate then return nil, false end
        return daylight.secondsUntilChange(tod, dawn, dusk, rate), false
    end

    -- Daylight mode's tick (daylight story 1): true when it handled the tick (drew, or hid for "no sky"), false to fall
    -- back to Time mode for this tick (a sky without usable Dawn Time / Dusk Time, or one stopped for STOPPED_TICKS:
    -- one WARN per reason).
    local function daylightTick()
        local stopped
        if mode == "Daylight" then stopped = time.readStopped() end
        stoppedTicks = stopped and stoppedTicks + 1 or 0
        local tod, dawn, dusk = time.readDaylight()
        if not tod then
            if dawn == "no sky" then hide(dawn) return true end
            if not warned.daylightRead and nWarned < 8 then
                warned.daylightRead, nWarned = true, nWarned + 1
                log.warn("daylight unreadable (%s); showing the time instead", tostring(dawn))
            end
            return false
        end
        local okC, why = daylight.check(dawn, dusk)
        if not okC then
            if not warned.daylightValues and nWarned < 8 then
                warned.daylightValues, nWarned = true, nWarned + 1
                log.warn("daylight unusable (%s); showing the time instead", why)
            end
            return false
        end
        if stoppedTicks >= STOPPED_TICKS then -- nothing to count down to: the countdown would stand still
            if not warned.daylightStopped and nWarned < 8 then
                warned.daylightStopped, nWarned = true, nWarned + 1
                log.warn("daylight stopped (%s); showing the time instead", stopped)
            end
            return false
        end
        local day = daylight.isDay(tod, dawn, dusk)
        local kind, value, paused = "min", nil, false
        if mode == "RealTime" then
            local seconds
            seconds, paused = realSeconds(tod, dawn, dusk, day)
            if seconds then kind, value = "sec", seconds end
        end
        value = value or daylight.minutesUntilChange(tod, dawn, dusk)
        -- On a client the sky's once-a-second replication snap can step Time of Day back briefly (time.shouldShow): a
        -- countdown that rises by a minute (or second) or two within the same day or night is that snap, so the shown
        -- value stays.
        local held = lastKey ~= nil and lastDay == day and lastKind == kind and value > lastValue and value - lastValue <= HOLD_BACK
        if held then value = lastValue end
        local text = (kind == "sec" and daylight.formatSeconds or daylight.format)(value)
        if paused then text = text .. PAUSED end
        local key = (day and "day " or "night ") .. text
        local coming = day and "moon" or "sun" -- the icon says what the countdown runs to
        lastDay, lastKind, lastValue = day, kind, value
        if key ~= lastKey then
            local flipped = lastKey == nil or lastKey:sub(1, 3) ~= key:sub(1, 3)
            local t1 = timing and micros()
            setIcon(coming)
            ui.set(el, text)
            if timing then cost.set = cost.set + (micros() - t1) end
            cost.sets = cost.sets + 1
            lastKey, last = key, nil
            if flipped then log.info("ICON %s (%s until %s)", coming, text, day and "dusk" or "dawn") end
            log.debug("SHOW %s %s", coming, text)
            if not visible then log.info("VISIBLE %s %s (daylight)", coming, text) end
        end
        if not visible then setShown(true) end
        visible = true
        return true
    end

    local function tick()
        local t0 = timing and micros()
        ticks = ticks + 1
        if mode ~= "Time" and daylightTick() then
            if timing then cost.read = cost.read + (micros() - t0) end
            return
        end
        local h, m = time.read()
        if timing then cost.read = cost.read + (micros() - t0) end
        local note, level = time.takeNote()
        if note then log[level == "warn" and "warn" or "info"]("%s", note) end
        if not h then hide(m) return end
        local b, perDay = time.slot(h, m, n)
        -- A new slot shows, except one or two behind the shown one: on a client the sky's once-a-second replication
        -- snap can step the time back briefly (time.shouldShow).
        if lastKey then last, lastKey = nil, nil end -- daylight text was shown: the time shows at once
        if time.shouldShow(last, b, perDay) then
            local text = time.format(h, m, n)
            local t1 = timing and micros()
            setIcon("clock")
            ui.set(el, text)
            if timing then cost.set = cost.set + (micros() - t1) end
            cost.sets = cost.sets + 1
            last = b
            local t2 = timing and micros()
            log.debug("SHOW %s", text)
            if timing then cost.log = cost.log + (micros() - t2) end
            if not visible then log.info("VISIBLE %s (updateEvery=%d)", text, n) end
        end
        -- Shown once per appearance: core makes a repeated setVisible a no-op, but even a no-op call costs a few
        -- tens of microseconds a tick (its game-thread check and lookup), so it isn't repeated.
        if not visible then setShown(true) end
        visible = true
    end

    local function timedTick()
        local t0 = total and micros()
        local okT, err = pcall(tick)
        if not okT then
            if not warned.tick then warned.tick = true; log.warn("tick failed: %s", tostring(err)) end
            pcall(setShown, false)
            last, lastKey, visible = nil, nil, false
        end
        if t0 then
            local dt = micros() - t0
            cost.n, cost.sum = cost.n + 1, cost.sum + dt
            if dt > cost.max then cost.max = dt end
            if cost.n >= COST_EVERY then
                -- avg/max cover the whole tick; read is time.read, set is core's ui.text.set (n of them changed the
                -- text), log is the DEBUG SHOW line itself (0 without debug), all averaged over the ticks.
                log[settings.profile and "info" or "debug"]("TICK n=%d avg %.1f max %d us (read %.1f, set %.1f over %d changes, log %.1f)", cost.n, cost.sum / cost.n,
                    cost.max, cost.read / cost.n, cost.set / cost.n, cost.sets, cost.log / cost.n)
                cost.n, cost.sum, cost.max, cost.read, cost.set, cost.sets, cost.log = 0, 0, 0, 0, 0, 0, 0
            end
        end
    end

    -- A map change: the remembered sky path belongs to the old world, and the shown time to the old match (the main
    -- menu has a sky too, so a travel need not pass through "no sky"). Hide now; the next tick sets the new world's
    -- time before showing it, so the old time never flashes on the new HUD.
    pcall(RegisterLoadMapPostHook, function()
        pcall(time.forget)
        pcall(setShown, false)
        last, lastKey, visible, stoppedTicks = nil, nil, false, 0
        tracker:reset()
        toldRate = false
    end)

    -- A changed updateEvery (the Mod Manager, or anyone through core.settings) applies at the next tick: last is
    -- forgotten, so the next tick sets the text with the new rounding.
    local okW, errW = pcall(function()
        return cs.watch(function(key, value)
            if key == "mode" then
                if not validMode(value) then log.warn("mode changed to %s, which isn't Time, Daylight or RealTime; keeping %s", tostring(value), mode) return end
                if value == mode then return end
                mode, last, lastKey, stoppedTicks = value, nil, nil, 0
                tracker:reset()
                log.info("SETTING mode=%s", mode)
                return
            end
            if key ~= "updateEvery" then return end
            if not validEvery(value) then log.warn("updateEvery changed to %s, which isn't an integer from 1 to 60; keeping %d", tostring(value), n) return end
            if value == n then return end
            n, last = value, nil
            log.info("SETTING updateEvery=%d", n)
        end)
    end)
    if not okW then log.warn("could not watch %s's settings (%s); a changed updateEvery applies after a restart", CORE, tostring(errW)) end

    -- A game-thread loop registered from the game thread (onReady runs there). Never LoopAsync + ExecuteInGameThread:
    -- in the pinned UE4SS those can lose their callback (core's ui/hud.lua).
    local okL, res = pcall(LoopInGameThreadWithDelay, TICK_MS, timedTick)
    if not okL then log.error("could not start the clock's loop: %s. %s will not run.", tostring(res), ME) return end
    log.info("MODE %s", mode)
    log.info("READY updateEvery=%d element=%s", n, ELEMENT)
end

client.connect{
    mod = ME, need = NEED,
    onReady = function(core)
        local okR, err = pcall(start, core)
        if not okR then print(("[%s] ERROR start failed: %s\n"):format(ME, tostring(err))) end
    end,
    -- connect has already logged the one line naming the cause (CAP-3: exactly one [HudClock] line). Nothing to add.
    onFail = function() end,
}
