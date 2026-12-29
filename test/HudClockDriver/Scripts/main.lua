-- HudClockDriver: the clock's test driver (clock story 4). Installed only by deploy.ps1 -Test, never shipped; the clock
-- itself carries no test code. Plain UE4SS Lua: it doesn't connect to core (no-core runs without it), and it can't
-- reach the clock's Lua state, so it judges the clock by what is on the HUD: the clock's widget, found in the live
-- InventoryUI_C canvas by core's tag (ToolTipText "<core>:HudClock:clock.time"), its text, its visibility and the HUD's.
--
-- mods.txt order (deploy.ps1): <Core>, HudClockDriver, HudClock. The driver's main.lua runs before the clock's, which
-- old-core needs.
--
-- Scenarios (Scripts/scenario.txt, written by deploy.ps1):
--   match:    menu -> SmallMap?listen -> touchdown -> clock drawn top-right, HH:MM, matching the sky; time forced
--             forward on the host (the sky's Time of Day) -> the text follows; menu -> not drawn; match 2 -> again.
--   step5:    (deploy -UpdateEvery 5) in a match, time frozen and set to chosen minutes: the clock shows each
--             minute rounded down to 5 and changes only at multiples of 5.
--   rebuild:  in a match, RemoveAllWidgets and re-add the HUD: the clock is drawn again, one widget.
--   no-core:  (run.ps1 moves core aside) in a match: no clock widget; the [HudClock] line is judged by check.ps1.
--   old-core: (run.ps1 sets core's installed mod.json to 0.1.0) publishes that version as <core>.version before the
--             clock connects, as an old core would; in a match: no clock widget.
--   measure:  story 2 part A, as host: Time of Day once a second for 2 min at each Time Speed (1.5, 1.0, 0.5),
--             UDS's minute event (Check for Time Event Dispatchers / Event Minute), the map's text against the sky's
--             H/M/S, the wrap at 2400, and which skies FindAllOf sees after each travel.
--   speed:    story 5, as host: Time of Day and the shown text every 50 ms for 30 s at Fast, then Normal; one
--             SPEEDSUM line per speed counts the text's changes by step size (check.ps1 judges them).
--   pair-client: story 5, B in a pair run (test/pair/hud-clock-scenarios.ps1): never travels or presses keys; once in the
--             host's match it samples the clock's text and its own (replicated) sky every 50 ms for 120 s and logs
--             one PAIRSUM line: the text's steps (none may go back) and how often the sky stepped back. Then (daylight
--             story 2) mode RealTime through core.settings: the countdown drops by 60 s of wall clock.
--   daylight:  see "daylight" below (as host): Time, Daylight and RealTime modes.
--   shadow:    ticket 3, see "shadow" below (as host): the Nightmare shadow on the text and icon, with/without shots.
-- Keys it can't press itself (Enter for touchdown) go to run.ps1 through request.txt / done.txt next to this file.
-- Never keeps a UObject across steps: only paths, re-found with StaticFindObject.
local CORE = "Nucleus"   -- core's name: the one place the driver spells it
local CLOCK = "HudClock"    -- the clock's connect name (its log tag and its tag's mod part)
local ELEMENT = "clock.time"
local scriptDir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]")
local ME = "HudClockDriver"

local function say(fmt, ...) print("[" .. ME .. "] " .. string.format(fmt, ...) .. "\n") end

local SCENARIO = "match"
do
    local f = io.open(scriptDir .. "\\scenario.txt", "r")
    if f then SCENARIO = (f:read("*a") or ""):match("^%s*([%w%-]+)") or SCENARIO; f:close() end
end
say("SCENARIO %s", SCENARIO)

-- old-core: an old core publishes its own version. The installed core's mod.json says what version to pretend.
if SCENARIO == "old-core" then
    local modsDir = scriptDir:match("^(.*)[/\\][^/\\]+[/\\][Ss]cripts$")
    local f = io.open(modsDir .. "\\" .. CORE .. "\\mod.json", "r")
    local claimed = f and (f:read("*a") or ""):match('"version"%s*:%s*"([^"]+)"')
    if f then f:close() end
    if claimed then
        ModRef:SetSharedVariable(CORE:lower() .. ".version", claimed)
        say("OLDCORE published %s.version=%s (from %s's installed mod.json)", CORE:lower(), claimed, CORE)
    else
        say("FAIL OLDCORE could not read the version from %s's installed mod.json", CORE)
    end
end

local REQ, DONE = scriptDir .. "\\request.txt", scriptDir .. "\\done.txt"
os.remove(REQ); os.remove(DONE)

local MENU_MAP = "/Game/Maps/NewMainMenu"
local MATCH_MAP = "/Game/Maps/SmallLoweIsland/SmallMap"
local TEXT_SHORT = "WBP_" .. CORE .. "Text_C"
local PANEL_SHORT = "WBP_" .. CORE .. "Panel_C"
local BOX_TAG = CORE:lower() .. ":" .. CLOCK .. ":clock.box"
local TAG = CORE:lower() .. ":" .. CLOCK .. ":" .. ELEMENT
local GAP = 16 -- core's "normal" gap: the clock's corner inset in canvas units
local TO_HMS = "Time Of Day to H/M/S"

local S = { failures = 0, checks = 0 }

local function valid(o)
    if o == nil then return false end
    local ok, v = pcall(function() return o:IsValid() end)
    return ok and v == true
end
local function found(path) local o = path and StaticFindObject(path) return valid(o) and o or nil end
local function pathOf(o) return (o:GetFullName():gsub("^%S+ ", "")) end
local function check(cond, fmt, ...)
    S.checks = S.checks + 1
    if not cond then S.failures = S.failures + 1 end
    say("%s " .. fmt, cond and "OK" or "FAIL", ...)
    return cond
end
local function pc() return FindFirstOf("PlayerController") end
local function worldName() local p = pc() return valid(p) and p:GetWorld():GetFullName() or "" end
local function GS() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end
local function WLL() return StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") end

local function liveHud()
    for _, w in ipairs(FindAllOf("InventoryUI_C") or {}) do
        if valid(w) and w:IsInViewport() then return w end
    end
    return nil
end

-- ---------------------------------------------------------------- the sky (host side; test only)
local function sky()
    local s = FindFirstOf("Ultra_Dynamic_Sky_C")
    return valid(s) and s or nil
end
local function outNumber(t) for _, v in pairs(t) do if type(v) == "number" then return v end end end
-- hour, minute, second of the live sky, through its own conversion; nil when there's none.
local function skyHms(s)
    s = s or sky()
    if not s then return nil end
    local tod = s["Time of Day"]
    local oh, om, os_, of = {}, {}, {}, {}
    s[TO_HMS](s, tod, oh, om, os_, of)
    return outNumber(oh), outNumber(om), outNumber(os_), tod
end
local function hhmm(h, m, n)
    n = n or 1
    local t = (math.floor(h) * 60 + math.floor(m)) % 1440
    local hh, mm = t // 60, t % 60
    mm = mm - mm % n
    return string.format("%02d:%02d", hh, mm)
end
-- The clock reads every 250 ms (story 5) and a game minute lasts 0.55 to 1.67 real s (Day Length 10 + Night Length
-- 10 min at Time Speed 1.5 to 0.5; measure scenario), so the text may trail the sky by up to LAG game minutes.
local LAG = 1
-- lead: on a client the clock may also be up to 2 minutes ahead of its sky for a moment (it holds back the sky's
-- replication snap; clock story 5), so a client check passes lead = 2.
local function lagging(text, h, m, n, lead)
    if not (text and h) then return false end
    for d = -(lead or 0), LAG do if text == hhmm(h, m - d, n) then return true end end
    return false
end
-- Time of Day for hour:minute, a fifth of the way into the minute (so a frozen sky never sits on a boundary).
local function todOf(h, m) return h * 100 + (m + 0.2) * 100 / 60 end

-- ---------------------------------------------------------------- the clock as drawn
-- The clock's widgets in the live HUD's canvas (by tag), the first one, and the HUD.
local function clockWidgets()
    local hud = liveHud()
    if not hud then return nil, 0, nil end
    local okC, canvas = pcall(function() return hud.OwningCanvas end)
    if not okC or not valid(canvas) then return nil, 0, hud end
    local first, n, box = nil, 0, nil
    for i = 0, canvas:GetChildrenCount() - 1 do
        local c = canvas:GetChildAt(i)
        if valid(c) and c:GetClass():GetFName():ToString() == TEXT_SHORT then
            local ok, t = pcall(function() return c.ToolTipText:ToString() end)
            if ok and t == TAG then n = n + 1; first = first or c end
        elseif valid(c) and c:GetClass():GetFName():ToString() == PANEL_SHORT then
            -- With core's icon support the clock's text sits in a horizontal panel (daylight story 1): the icon, then the text.
            local okP, pt = pcall(function() return c.CoreTag:ToString() end)
            if okP and pt == BOX_TAG then
                box = box or c
                local okB, hbox = pcall(function() return c.HBox end)
                if okB and valid(hbox) then
                    for j = 0, hbox:GetChildrenCount() - 1 do
                        local t = hbox:GetChildAt(j)
                        if valid(t) and t:GetClass():GetFName():ToString() == TEXT_SHORT then
                            local ok2, tag = pcall(function() return t.ToolTipText:ToString() end)
                            if ok2 and tag == TAG then n = n + 1; first = first or t end
                        end
                    end
                end
            end
        end
    end
    return first, n, hud, box
end
local function textOf(w) local ok, t = pcall(function() return w.Text:GetText():ToString() end) return ok and t or nil end
local function hiddenVis(v) return v == 1 or v == 2 end -- ESlateVisibility Collapsed, Hidden

-- One snapshot: { widgets, text, collapsed, hudVisible, drawn }.
local function state()
    local w, n, hud, box = clockWidgets()
    local st = { widgets = n, hud = hud ~= nil, box = box ~= nil }
    if hud then st.hudVisible = not hiddenVis(tonumber(hud:GetVisibility())) end
    if w then
        st.text = textOf(w)
        st.collapsed = hiddenVis(tonumber(w:GetVisibility()))
        st.path = pathOf(w)
    end
    st.drawn = n >= 1 and st.collapsed == false and st.hudVisible == true
    return st, box or w, hud -- the corner is the panel's when the clock has one
end
local function stateText(st)
    return string.format("widgets=%d text=%s collapsed=%s hudVisible=%s drawn=%s", st.widgets, tostring(st.text),
        tostring(st.collapsed), tostring(st.hudVisible), tostring(st.drawn))
end

-- The widget sits in the canvas's top-right corner, GAP from both edges, inside the canvas.
local function checkCorner(phase, w, hud)
    pcall(function() w:ForceLayoutPrepass() end)
    local slot = w.Slot
    local an, al, pos = slot:GetAnchors(), slot:GetAlignment(), slot:GetPosition()
    local ds = w:GetDesiredSize()
    local world = hud:GetWorld()
    local vp, scale = WLL():GetViewportSize(world), WLL():GetViewportScale(world)
    local cw, ch = vp.X / scale, vp.Y / scale
    local left = an.Minimum.X * cw + pos.X - al.X * ds.X
    local top = an.Minimum.Y * ch + pos.Y - al.Y * ds.Y
    local right, bottom = left + ds.X, top + ds.Y
    local near = function(a, b) return math.abs(a - b) <= 0.5 end
    local inside = left >= 0 and top >= 0 and right <= cw and bottom <= ch and ds.X > 0 and ds.Y > 0
    check(near(cw - right, GAP) and near(top, GAP) and inside and left > cw / 2 and bottom < ch / 2,
        "CORNER %s clock in the top-right corner: rect=(%.0f,%.0f)-(%.0f,%.0f) gapRight=%.1f gapTop=%.1f canvas=(%.0fx%.0f) inside=%s",
        phase, left, top, right, bottom, cw - right, top, cw, ch, tostring(inside))
end

-- ---------------------------------------------------------------- steps and key requests
local seq = 0
local function request(cmd)
    seq = seq + 1
    local f = io.open(REQ, "w"); f:write(seq .. " " .. cmd); f:close()
    local mine = seq
    return function()
        local d = io.open(DONE, "r")
        if not d then return false end
        local s = d:read("*a"); d:close()
        return tonumber(s) == mine
    end
end
local function after(sec) local t = os.clock() + sec return function() return os.clock() >= t end end

local steps = {}
local function step(name, fn) steps[#steps + 1] = { name = name, fn = fn } end

local function waitWorld(phase, mapPart, timeout)
    step(phase .. ": world", function()
        return function()
            if worldName():find(mapPart, 1, true) then say("WORLD %s %s", phase, worldName():match("/Game/[^ ]+") or "?") return true end
            return false
        end, timeout, phase .. " world " .. mapPart
    end)
end
local function waitHud(phase, timeout)
    step(phase .. ": hud", function()
        local since
        return function()
            local hud = liveHud()
            if hud then
                since = since or os.clock()
                if os.clock() - since >= 3 then S.hudPath = pathOf(hud) say("HUD %s %s", phase, S.hudPath) return true end
            end
            return false
        end, timeout, phase .. " live HUD"
    end)
end
local function travel(phase, map, options)
    step(phase .. ": travel", function()
        say("TRAVEL %s OpenLevel %s%s", phase, map, options ~= "" and ("?" .. options) or "")
        GS():OpenLevel(pc(), FName(map), true, options)
        return after(3), 5, "travel start"
    end)
end
local function touchdown(phase)
    step(phase .. ": touchdown", function()
        say("TOUCHDOWN %s requesting Enter", phase)
        return request("key ENTER"), 20, "touchdown key"
    end)
end
local function enterMatch(phase)
    travel(phase, MATCH_MAP, "listen")
    waitWorld(phase, "SmallMap", 150)
    touchdown(phase)
    waitHud(phase, 90)
end
local function toMenu(phase)
    travel(phase, MENU_MAP, "")
    waitWorld(phase, "NewMainMenu", 150)
    waitHud(phase, 60)
end

-- Which skies exist right after a travel (risk: FindFirstOf returning the previous world's sky).
local function skies(phase)
    step(phase .. ": skies", function()
        local list = {}
        for _, s in ipairs(FindAllOf("Ultra_Dynamic_Sky_C") or {}) do if valid(s) then list[#list + 1] = pathOf(s) end end
        local first = sky()
        say("SKIES %s n=%d first=%s all=%s", phase, #list, first and pathOf(first) or "none", table.concat(list, ", "))
        local w = worldName():match("/Game/[^ :]+") or "?"
        if first then
            check(pathOf(first):find((w:gsub("%.[^.]*$", "")), 1, true) ~= nil, "SKYWORLD %s FindFirstOf's sky belongs to the current world %s (%s)", phase, w, pathOf(first))
        end
    end)
end

-- ---------------------------------------------------------------- clock checks
-- Waits until the clock is drawn, then checks it: one widget, HH:MM matching the sky, top-right.
local function clockShown(phase, n, lead)
    step(phase .. ": clock drawn", function()
        return function() return state().drawn end, 15, phase .. " clock drawn"
    end)
    step(phase .. ": clock check", function()
        local st, w, hud = state()
        say("STATE %s %s", phase, stateText(st))
        check(st.widgets == 1, "ONE %s exactly one clock widget (found %d)", phase, st.widgets)
        check(type(st.text) == "string" and st.text:match("^%d%d:%d%d$") ~= nil, "FORMAT %s text is HH:MM (%s)", phase, tostring(st.text))
        local h, m = skyHms()
        local want = h and hhmm(h, m, n)
        -- The clock reads every 250 ms: the sky may have moved on since (LAG).
        check(want ~= nil and lagging(st.text, h, m, n, lead), "MATCHES %s text %s matches the sky's %s (H/M/S %s:%s)", phase, tostring(st.text), tostring(want), tostring(h), tostring(m))
        if w and hud then checkCorner(phase, w, hud) end
        S.lastText = st.text
    end)
end

-- Host only (listen server): moves the sky's Time of Day forward by `minutes` and waits for the text to follow.
local function forceForward(phase, minutes)
    step(phase .. ": force time forward", function()
        local s = sky()
        if not check(s ~= nil, "SKY %s live sky found", phase) then return end
        local tod = s["Time of Day"]
        local new = (tod + minutes * 100 / 60) % 2400
        s["Time of Day"] = new
        say("FORCE %s Time of Day %.2f -> %.2f (+%d game minutes); clock showed %s", phase, tod, new, minutes, tostring(S.lastText))
        S.forcedFrom = S.lastText
        -- The time also moves on by itself, so wait for the text to reach the forced time, not just to change.
        return function()
            local st = state()
            local h, m = skyHms()
            return st.drawn and st.text ~= S.forcedFrom and lagging(st.text, h, m)
        end, 5, phase .. " clock followed the forced time"
    end)
    step(phase .. ": changed", function()
        local st = state()
        local h, m = skyHms()
        local want = h and hhmm(h, m)
        check(st.text ~= S.forcedFrom and lagging(st.text, h, m),
            "CHANGED %s %s -> %s within 5 s, the sky says %s", phase, tostring(S.forcedFrom), tostring(st.text), tostring(want))
        S.lastText = st.text
    end)
end

local function notDrawn(phase)
    step(phase .. ": clock not drawn", function()
        local since = os.clock()
        return function() return os.clock() - since >= 3 end, 10, phase .. " settle"
    end)
    step(phase .. ": not drawn check", function()
        local st = state()
        say("STATE %s %s", phase, stateText(st))
        check(not st.drawn, "NOTDRAWN %s the clock is not drawn (%s)", phase, stateText(st))
        check(st.widgets <= 1, "ONE %s at most one clock widget (found %d)", phase, st.widgets)
    end)
end

local function noClock(phase, seconds)
    step(phase .. ": watch for a clock", function()
        local since = os.clock()
        S.maxWidgets = 0
        return function()
            local _, n = clockWidgets()
            if n > S.maxWidgets then S.maxWidgets = n end
            return os.clock() - since >= seconds
        end, seconds + 5, phase .. " watch"
    end)
    step(phase .. ": no clock", function()
        check(S.maxWidgets == 0, "NOCLOCK %s no clock widget on the HUD for %d s (max seen %d)", phase, seconds, S.maxWidgets)
    end)
end

-- A few minutes in a match with nothing else going on, so the clock logs several read-tick cost lines (one per 60
-- ticks) and the text keeps following the sky. Checked once at the end.
local IDLE_S = 200
local function idle(phase, seconds)
    step(phase .. ": idle", function()
        say("IDLE %s %d s in the match from here", phase, seconds)
        local since = os.clock()
        return function() return os.clock() - since >= seconds end, seconds + 10, phase .. " idle"
    end)
    clockShown(phase .. "-idle")
end

-- ---------------------------------------------------------------- scenarios
local function buildMatch()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    notDrawn("menu1")
    enterMatch("match1")
    skies("match1")
    clockShown("match1")
    forceForward("match1", 120)
    forceForward("match1", 61)
    toMenu("menu2")
    skies("menu2")
    notDrawn("menu2")
    enterMatch("match2")
    skies("match2")
    clockShown("match2")
    forceForward("match2", 300)
    idle("match2", IDLE_S)
end

-- updateEvery = 5: the sky is frozen ('Animate Time of Day' off) and set to chosen minutes.
local STEP5 = { { 10, 2, "10:00" }, { 10, 4, "10:00" }, { 10, 5, "10:05" }, { 10, 7, "10:05" }, { 10, 9, "10:05" },
                { 10, 10, "10:10" }, { 10, 59, "10:55" }, { 11, 0, "11:00" }, { 23, 58, "23:55" }, { 0, 3, "00:00" } }
local function buildStep5()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    enterMatch("match1")
    clockShown("match1", 5)
    step("match1: freeze time", function()
        local s = sky()
        if not check(s ~= nil, "SKY match1 live sky found") then return end
        S.animate = s["Animate Time of Day"]
        s["Animate Time of Day"] = false
        say("FREEZE match1 Animate Time of Day %s -> false", tostring(S.animate))
    end)
    for i, c in ipairs(STEP5) do
        local h, m, want = c[1], c[2], c[3]
        step(("match1: set %02d:%02d"):format(h, m), function()
            local s = sky()
            if not s then return end
            S.beforeSet = state().text
            s["Time of Day"] = todOf(h, m)
            local since = os.clock()
            -- The clock reads every 250 ms; 2.2 s leaves room for a slow frame or two.
            return function() return os.clock() - since >= 2.2 end, 5, "step5 wait"
        end)
        step(("match1: shows %s"):format(want), function()
            local st = state()
            local sh, sm = skyHms()
            -- If the freeze didn't hold, judge against the sky's actual time, rounded down to 5.
            local actual = sh and hhmm(sh, sm, 5)
            check(st.text == want or (actual ~= nil and actual ~= hhmm(h, m, 5) and st.text == actual),
                "STEP5 %d set %02d:%02d -> shows %s (want %s; sky now %s:%s)", i, h, m, tostring(st.text), want, tostring(sh), tostring(sm))
            check(st.text ~= nil and tonumber(st.text:sub(4, 5)) % 5 == 0, "MULT5 %d %s is a multiple of 5 minutes", i, tostring(st.text))
        end)
    end
    step("match1: unfreeze", function()
        local s = sky()
        if s and S.animate ~= nil then s["Animate Time of Day"] = S.animate end
        say("UNFREEZE match1 Animate Time of Day -> %s", tostring(S.animate))
    end)
end

local function buildRebuild()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    enterMatch("match1")
    clockShown("match1")
    step("match1: RemoveAllWidgets", function()
        local hud = liveHud()
        if not check(hud ~= nil, "HUD match1 live before RemoveAllWidgets") then return end
        S.hudPath = pathOf(hud)
        WLL():RemoveAllWidgets(hud:GetWorld())
        say("REBUILD match1 RemoveAllWidgets (HUD %s)", S.hudPath)
        return after(2), 5, "after RemoveAllWidgets"
    end)
    step("match1: gone", function()
        local _, n = clockWidgets()
        say("REBUILD match1 after RemoveAllWidgets: live HUD=%s clock widgets=%d", tostring(liveHud() ~= nil), n)
    end)
    step("match1: re-add the HUD", function()
        local hud = found(S.hudPath)
        if not check(hud ~= nil, "HUD match1 still exists after RemoveAllWidgets (%s)", tostring(S.hudPath)) then return end
        hud:AddToViewport(0)
        say("REBUILD match1 AddToViewport(0)")
    end)
    clockShown("match1-rebuilt")
end

local function buildNoClock()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    enterMatch("match1")
    noClock("match1", 15)
end

-- ---------------------------------------------------------------- measure (story 2 part A)
local MEASURE_SPEEDS = { { "Fast", 1.5 }, { "Normal", 1.0 }, { "Long", 0.5 } }
local MEASURE_SECONDS = 120
-- The Journal map's own text (MapWidget_C.GetText_0), from a map widget whose cached DynamicSky is set (it's cached on
-- Construct, so a map never opened reads "00:00" from no sky): "n/a" without a map widget, "nosky" without a live one.
local function mapText()
    local any = false
    for _, m in ipairs(FindAllOf("MapWidget_C") or {}) do
        if valid(m) then
            any = true
            local okS, sk = pcall(function() return m.DynamicSky end)
            if okS and valid(sk) then
                local ok, t = pcall(function() return m:GetText_0():ToString() end)
                return ok and t or ("error: " .. tostring(t))
            end
        end
    end
    return any and "nosky" or "n/a"
end
local function buildMeasure()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    skies("menu1")
    enterMatch("match1")
    skies("match1")
    step("match1: minute hook", function()
        -- UDS broadcasts Every Minute from this timer function when Event Minute changes (decompiled sky).
        local fn = "/Game/UltraDynamicSky/Blueprints/Ultra_Dynamic_Sky.Ultra_Dynamic_Sky_C:Check for Time Event Dispatchers"
        local okH, err = pcall(RegisterHook, fn, function(ctx)
            pcall(function()
                local s = ctx:get()
                local em = s["Event Minute"]
                if em ~= S.eventMinute then
                    S.eventMinute = em
                    local h, m, sec, tod = skyHms(s)
                    say("MEASURE minute-event t=%.3f eventMinute=%s tod=%.3f hms=%s:%s:%s", os.clock(), tostring(em), tod or -1, tostring(h), tostring(m), tostring(sec))
                end
            end)
        end)
        say("MEASURE hook %s ok=%s %s", fn, tostring(okH), okH and "" or tostring(err))
        local s = sky()
        if s then
            say("MEASURE sky %s TimeSpeed=%s DayLength=%s NightLength=%s Animate=%s CheckPeriod=%s ReplicationPeriod=%s",
                pathOf(s), tostring(s["Time Speed"]), tostring(s["Day Length"]), tostring(s["Night Length"]),
                tostring(s["Animate Time of Day"]), tostring(s["Time Event Dispatcher Check Period"]), tostring(s["Time of Day Replication Period"]))
        end
    end)
    for _, sp in ipairs(MEASURE_SPEEDS) do
        local name, speed = sp[1], sp[2]
        step("match1: speed " .. name, function()
            local s = sky()
            if not s then return end
            s["Time Speed"] = speed
            say("MEASURE speed %s Time Speed=%s", name, tostring(s["Time Speed"]))
            local t0, nextAt = os.clock(), os.clock()
            return function()
                local now = os.clock()
                if now >= nextAt then
                    nextAt = nextAt + 1
                    local h, m, sec, tod = skyHms()
                    say("MEASURE sample speed=%s t=%.3f tod=%.4f hms=%s:%s:%s map=%s", name, now - t0, tod or -1, tostring(h), tostring(m), tostring(sec), mapText())
                end
                return now - t0 >= MEASURE_SECONDS
            end, MEASURE_SECONDS + 10, "measure " .. name
        end)
    end
    step("match1: wrap", function()
        local s = sky()
        if not s then return end
        s["Time Speed"] = 1.0
        s["Time of Day"] = 2399.0
        say("MEASURE wrap set Time of Day 2399.0")
        local t0, nextAt = os.clock(), os.clock()
        return function()
            local now = os.clock()
            if now >= nextAt then
                nextAt = nextAt + 1
                local h, m, sec, tod = skyHms()
                say("MEASURE wrap t=%.3f tod=%.4f hms=%s:%s:%s days=%s", now - t0, tod or -1, tostring(h), tostring(m), tostring(sec), tostring(sky() and sky()["Total Days Elapsed"]))
            end
            return now - t0 >= 30
        end, 40, "measure wrap"
    end)
    toMenu("menu2")
    skies("menu2")
    enterMatch("match2")
    skies("match2")
end

-- ---------------------------------------------------------------- cost: what each part of a clock read costs
-- Times, on the game thread in a match, each engine call the clock's tick makes, N times each, with core's monotonic
-- clock (its native is registered into every Lua state). Diagnostic only.
local function costProfile(phase, N)
    step(phase .. ": cost", function()
        local us = _G[CORE .. "_ClockMicros"]
        if not check(type(us) == "function", "COSTCLOCK %s %s_ClockMicros available", phase, CORE) then return end
        local s = sky()
        if not check(s ~= nil, "SKY %s live sky found", phase) then return end
        local path = pathOf(s)
        local function run(label, fn)
            local t0 = us()
            for _ = 1, N do fn() end
            say("COST %s %s avg %.1f us (n=%d)", phase, label, (us() - t0) / N, N)
        end
        local probe = StaticFindObject(path)
        say("COST %s StaticFindObject(%s) valid=%s", phase, path, tostring(valid(probe)))
        run("StaticFindObject+IsValid", function() local o = StaticFindObject(path); o:IsValid() end)
        -- The clock's own time.lua, loaded fresh into this state: the real read path, and whether it keeps its path.
        local modsDir = scriptDir:match("^(.*)[/\\][^/\\]+[/\\][Ss]cripts$")
        local okT, T = pcall(dofile, modsDir .. "\\" .. CLOCK .. "\\Scripts\\time.lua")
        if okT and type(T) == "table" then
            local h, m = T.read()
            say("COST %s time.read -> %s %s; remembered path %s", phase, tostring(h), tostring(m), tostring(T.skyPath()))
            run("time.read()", function() T.read() end)
            say("COST %s after the loop: remembered path %s", phase, tostring(T.skyPath()))
            S.costTime = T
        else
            say("COST %s could not load the clock's time.lua: %s", phase, tostring(T))
        end
        run("FindFirstOf", function() FindFirstOf("Ultra_Dynamic_Sky_C") end)
        local o = StaticFindObject(path)
        run("read Time of Day", function() return o["Time of Day"] end)
        run("index the function", function() return o[TO_HMS] end)
        local fn = o[TO_HMS]
        run("call Time Of Day to H/M/S", function() fn(o, 600.0, {}, {}, {}, {}) end)
        run("all of time.read's calls", function()
            local x = StaticFindObject(path); x:IsValid()
            local t = x["Time of Day"]; local f = x[TO_HMS]; f(x, t, {}, {}, {}, {})
        end)
        run("Lua H/M from Time of Day", function()
            local t = o["Time of Day"] % 2400 / 100
            local h = math.floor(t); local m = math.floor((t - h) * 60)
            return h, m
        end)
        run("print a log line", function() print("[" .. ME .. "] COST probe line\n") end)
    end)
end

-- ---------------------------------------------------------------- runner (game thread, every 250 ms)
local idx, waiting, busy, finished = 0, nil, false, false
local function finish()
    finished = true
    say("END result=%s checks=%d failures=%d", (S.failures == 0 and S.checks > 0) and "PASS" or "FAIL", S.checks, S.failures)
end
local function tick()
    if busy or finished then return end
    busy = true
    local ok, err = pcall(function()
        if waiting then
            if not waiting.pred() then
                if os.clock() <= waiting.deadline then return end
                check(false, "TIMEOUT %s", waiting.what)
            end
            waiting = nil
        end
        idx = idx + 1
        local s = steps[idx]
        if not s then finish() return end
        local pred, timeout, what = s.fn()
        if pred then waiting = { pred = pred, deadline = os.clock() + (timeout or 10), what = what or s.name } end
    end)
    if not ok then
        check(false, "STEP '%s' threw: %s", steps[idx] and steps[idx].name or "?", tostring(err))
        waiting = nil
    end
    busy = false
end

local function buildCost()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    enterMatch("match1")
    costProfile("match1", 200)
    -- The clock reads every 250 ms, not in a tight loop: the same calls, sampled one per second for 30 s.
    step("match1: cold cost", function()
        local us = _G[CORE .. "_ClockMicros"]
        local T = S.costTime
        if not (us and T) then return end
        local acc = { read = 0, prop = 0, n = 0, maxRead = 0 }
        local nextAt = os.clock()
        return function()
            if os.clock() < nextAt then return false end
            nextAt = nextAt + 1
            local t0 = us(); T.read(); local d = us() - t0
            acc.read = acc.read + d; if d > acc.maxRead then acc.maxRead = d end
            local t1 = us()
            local p = T.skyPath() and StaticFindObject(T.skyPath())
            if p and p:IsValid() then local x = p["Time of Day"] % 2400 / 100; local _ = math.floor(x) end
            acc.prop = acc.prop + (us() - t1)
            acc.n = acc.n + 1
            if acc.n >= 30 then
                say("COST match1 once a second: time.read avg %.1f max %d us; path+property+Lua math avg %.1f us (n=%d)",
                    acc.read / acc.n, acc.maxRead, acc.prop / acc.n, acc.n)
                return true
            end
            return false
        end, 45, "cold cost"
    end)
    idle("match1", IDLE_S)
end

-- ---------------------------------------------------------------- speed (clock story 5)
-- As host, Time of Day and the clock's shown text every 50 ms for SPEED_SECONDS at each Time Speed (the research run
-- that found the 1 s read skipping minutes), then one SPEEDSUM line per speed: how many times the text changed, and
-- by how many minutes (step1, step2, step3plus forward; back for any step backwards). check.ps1 judges it.
local SPEED_SECONDS = 30
-- Hour and minute of a Time of Day, by the sky's own formula (time.lua's hmFromTod).
local function hhOf(tod)
    local x = (tod % 2400) / 100
    local h = math.floor(x)
    return h, math.floor((x - h) * 60)
end
local function minuteOf(text)
    local h, m = tostring(text):match("^(%d%d):(%d%d)$")
    return h and tonumber(h) * 60 + tonumber(m) or nil
end
-- Counts one sampled text into acc; a change is the step from the previous sampled HH:MM (around midnight, a step
-- of more than 12 hours forward is a step back).
local function countStep(acc, text)
    local m = minuteOf(text)
    if m == nil then return end
    if acc.prev ~= nil and m ~= acc.prev then
        local d = (m - acc.prev) % 1440
        acc.changes = acc.changes + 1
        if d > 720 then acc.back = acc.back + 1
        elseif d == 1 then acc.step1 = acc.step1 + 1
        elseif d == 2 then acc.step2 = acc.step2 + 1
        else acc.step3plus = acc.step3plus + 1 end
        if d ~= 1 then say("SPEED step speed=%s %s -> %s", acc.name, acc.prevText, text) end
    end
    acc.prev, acc.prevText = m, text
end
local function buildSpeed()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    enterMatch("match1")
    clockShown("match1", 1)
    for _, sp in ipairs({ { "Fast", 1.5 }, { "Normal", 1.0 } }) do
        local name, speed = sp[1], sp[2]
        step("match1: fine " .. name, function()
            local s = sky()
            if not s then return end
            s["Time Speed"] = speed
            say("SPEED start %s Time Speed=%s", name, tostring(s["Time Speed"]))
            local t0, done, loop = os.clock(), false, nil
            local acc = { name = name, changes = 0, step1 = 0, step2 = 0, step3plus = 0, back = 0 }
            local okL, res = pcall(LoopInGameThreadWithDelay, 50, function()
                if done then return end
                pcall(function()
                    local sk = sky()
                    local tod = sk and sk["Time of Day"] or -1
                    local text = state().text
                    say("SPEED fine speed=%s t=%.3f tod=%.4f text=%s", name, os.clock() - t0, tod, tostring(text))
                    countStep(acc, text)
                end)
            end)
            if okL then loop = res end
            check(okL, "SPEEDLOOP %s 50 ms sample loop started (%s)", name, okL and "ok" or tostring(res))
            return function()
                if os.clock() - t0 < SPEED_SECONDS + 1.5 then return false end
                done = true
                if loop then pcall(CancelDelayedAction, loop) end
                say("SPEEDSUM speed=%s changes=%d step1=%d step2=%d step3plus=%d back=%d", name, acc.changes, acc.step1,
                    acc.step2, acc.step3plus, acc.back)
                return true
            end, SPEED_SECONDS + 15, "fine " .. name
        end)
    end
end

-- ---------------------------------------------------------------- real time (daylight story 2)
local setMode, settleFor -- defined with the daylight scenarios below
local function secondsOfText(text) local m, s = tostring(text):match("^(%d+):(%d%d)$") return m and (tonumber(m) * 60 + tonumber(s)) or nil end
local function ms(seconds) return string.format("%d:%02d", seconds // 60, seconds % 60) end

-- The shown M:SS drops by the elapsed wall-clock time (os.time) over at least `seconds` s, within 3 s. Starts at a
-- change of the text; starts over if day turns into night meanwhile.
local function realDrop(phase, seconds)
    step(phase .. ": real drop", function()
        local first, s0, t0, day, last, bad, rose = nil, nil, nil, nil, nil, 0, 0
        return function()
            local text = state().text
            local v = secondsOfText(text)
            local s = sky()
            local tod, dawn, dusk = s and s["Time of Day"], s and s["Dawn Time"], s and s["Dusk Time"]
            if type(tod) ~= "number" or type(dawn) ~= "number" or type(dusk) ~= "number" then return false end
            local isDay = tod % 2400 >= dawn and tod % 2400 < dusk
            if t0 and isDay ~= day then say("REAL %s day/night changed, starting over", phase); first, t0 = nil, nil end
            if not t0 then
                if not v then return false end
                first = first or v
                if v ~= first then s0, t0, day, last = v, os.time(), isDay, v; say("REAL %s from %s", phase, text) end
                return false
            end
            if not v then bad = bad + 1 else
                if v > last + 2 then rose = rose + 1 end
                last = v
            end
            local elapsed = os.time() - t0
            if elapsed < seconds + 1 then return false end
            check(v ~= nil and bad == 0 and rose == 0 and math.abs((s0 - v) - elapsed) <= 3,
                "REALDROP %s %s -> %s: dropped %s s in %d s of wall clock (samples without M:SS %d, rises %d)",
                phase, ms(s0), tostring(text), tostring(v and s0 - v), elapsed, bad, rose)
            return true
        end, seconds + 40, phase .. " the real-time countdown over " .. seconds .. " s"
    end)
end

-- ---------------------------------------------------------------- pair-client (clock story 5, in a pair run)
-- B joins the host's friends-only lobby (pair.ps1); B's sky is a client copy: the host replicates Time of Day once a
-- second and OnRep snaps B's value to it, so B's time can step back a little. The clock holds back a step back of 1-2
-- minutes; this samples what B's HUD shows against B's sky. Nothing is sent; only this machine's own state is read.
local PAIR_SECONDS = 120
local function buildPairClient()
    step("pair: in a match", function()
        return function()
            -- The join passes through /Game/Maps/Startup/GraphicsWarmup first (pair run 2026-11-19): not a match.
            local w = worldName()
            if w ~= "" and not w:find("NewMainMenu", 1, true) and not w:find("GraphicsWarmup", 1, true) and sky() then
                say("WORLD pair %s", w:match("/Game/[^ ]+") or "?")
                return true
            end
            return false
        end, 900, "pair world (joined the host's match)"
    end)
    waitHud("pair", 120)
    -- The game hides the HUD during the lobby countdown: wait for it to be drawn (the countdown, then touchdown).
    step("pair: wait for the HUD to show", function()
        return function() return state().drawn end, 300, "pair clock drawn after the lobby"
    end)
    clockShown("pair", 1, 2)
    step("pair: sample", function()
        local s = sky()
        say("PAIR start Time Speed=%s replicated=%s", tostring(s and s["Time Speed"]), tostring(s and s["Replicated Time of Day"]))
        local t0, done, loop = os.clock(), false, nil
        local acc = { name = "client", changes = 0, step1 = 0, step2 = 0, step3plus = 0, back = 0 }
        local sk = { n = 0, back = 0, backMinute = 0, ahead = 0, maxBack = 0 }
        local okL, res = pcall(LoopInGameThreadWithDelay, 50, function()
            if done then return end
            pcall(function()
                local s2 = sky()
                local tod = s2 and s2["Time of Day"]
                local text = state().text
                if type(tod) ~= "number" then return end
                sk.n = sk.n + 1
                -- A step back of the sky between two samples (not the wrap at 2400): the replication snap.
                if sk.prev and tod < sk.prev and sk.prev - tod < 1200 then
                    sk.back = sk.back + 1
                    if sk.prev - tod > sk.maxBack then sk.maxBack = sk.prev - tod end
                    local h1, m1 = hhOf(sk.prev); local h2, m2 = hhOf(tod)
                    if h1 * 60 + m1 ~= h2 * 60 + m2 then
                        sk.backMinute = sk.backMinute + 1
                        say("PAIR sky back %.4f -> %.4f (%02d:%02d -> %02d:%02d), text %s", sk.prev, tod, h1, m1, h2, m2, tostring(text))
                    end
                end
                sk.prev = tod
                -- The text ahead of the sky: the clock holding a value the sky stepped back from.
                local tm = minuteOf(text)
                if tm then
                    local h, m = hhOf(tod)
                    local d = (tm - (h * 60 + m)) % 1440
                    if d >= 1 and d <= 2 then sk.ahead = sk.ahead + 1 end
                end
                countStep(acc, text)
            end)
        end)
        if okL then loop = res end
        check(okL, "PAIRLOOP 50 ms sample loop started (%s)", okL and "ok" or tostring(res))
        return function()
            if os.clock() - t0 < PAIR_SECONDS then return false end
            done = true
            if loop then pcall(CancelDelayedAction, loop) end
            say("PAIRSUM changes=%d step1=%d step2=%d step3plus=%d back=%d samples=%d skyBack=%d skyBackMinute=%d maxSkyBack=%.4f heldAhead=%d",
                acc.changes, acc.step1, acc.step2, acc.step3plus, acc.back, sk.n, sk.back, sk.backMinute, sk.maxBack, sk.ahead)
            return true
        end, PAIR_SECONDS + 15, "pair sample"
    end)
    clockShown("pair-end", 1, 2)
    setMode("pair", "RealTime")
    realDrop("pair-real", 60)
    setMode("pair", "Time")
end

-- ---------------------------------------------------------------- daylight (daylight story 1)
-- daylight: Tower Island (the match map), as host. Time mode (clock icon + HH:MM), then the mode is changed through core.settings
-- (setFor, no restart) to Daylight: sun by day with the game time until dusk, then Time of Day is set just before dusk: the
-- icon flips to the moon at the moment the countdown reaches zero and the countdown wraps to the time until dawn; then back
-- to Time. daylight-bunker: the same on Bunker's level (opened directly; Bunker's pak is installed as a base pak): both modes
-- draw and follow that sky. Screenshots ("shot" requests; the VM runner saves them) at each state.
local IMG_SHORT = "WBP_" .. CORE .. "Image_C"
local ICON_TAG = CORE:lower() .. ":" .. CLOCK .. ":clock.icon"
local BUNKER_MAP = "/Game/Mods/Bunker/Maps/L_BunkerOne"

-- The icon's widget, by core's tag (CoreTag), anywhere in the live widgets.
local function iconWidget()
    local list = FindAllOf(IMG_SHORT) or {}
    local first, n = nil, 0
    for _, w in ipairs(list) do
        if valid(w) then
            local ok, t = pcall(function() return w.CoreTag:ToString() end)
            if ok and t == ICON_TAG then n = n + 1; first = first or w end
        end
    end
    return first, n
end
-- The icon's texture (its full name, nil when none), whether it is drawn (visible, tint alpha above 0).
local function iconState()
    local w, n = iconWidget()
    local st = { widgets = n }
    if w then
        st.collapsed = hiddenVis(tonumber(w:GetVisibility()))
        local okT, tex = pcall(function() return w.Img.Brush.ResourceObject end)
        st.tex = (okT and valid(tex)) and pathOf(tex) or nil
        local okA, a = pcall(function() return w.Img.ColorAndOpacity.A end)
        st.alpha = okA and a or nil
        local okR, r = pcall(function() return w.Img.ColorAndOpacity.R end)
        st.red = okR and r or nil
    end
    st.drawn = w ~= nil and st.collapsed == false and st.tex ~= nil and (st.alpha == nil or st.alpha > 0)
    return st, w
end
local function iconText(st)
    return string.format("widgets=%d tex=%s collapsed=%s alpha=%s drawn=%s", st.widgets, tostring(st.tex), tostring(st.collapsed), tostring(st.alpha), tostring(st.drawn))
end

-- The sky's day and what the countdown must read, by the same numbers (independent of the mod's code): units to the next
-- change * 0.6, rounded up.
local function skyDay()
    local s = sky()
    if not s then return nil end
    local tod, dawn, dusk = s["Time of Day"], s["Dawn Time"], s["Dusk Time"]
    if type(tod) ~= "number" or type(dawn) ~= "number" or type(dusk) ~= "number" then return nil end
    local t = tod % 2400
    local day
    if dawn < dusk then day = t >= dawn and t < dusk else day = t >= dawn or t < dusk end
    local target = day and dusk or dawn
    local units = (target - t) % 2400
    return { tod = t, dawn = dawn, dusk = dusk, day = day, minutes = math.max(1, math.ceil(units * 6 / 10 - 1e-9)) }
end
local function hm(minutes) return string.format("%d:%02d", minutes // 60, minutes % 60) end
local function minutesOfText(text) local h, m = tostring(text):match("^(%d+):(%d%d)$") return h and (tonumber(h) * 60 + tonumber(m)) or nil end

local function shot(label)
    step("shot " .. label, function()
        say("SHOT %s", label)
        return request("shot " .. label), 30, "shot " .. label
    end)
end
function settleFor(phase, seconds)
    step(phase .. ": settle", function()
        local t = os.clock()
        return function() return os.clock() - t >= seconds end, seconds + 5, phase .. " settle"
    end)
end
-- The match starts in the plane's dark cargo bay; for a shot that shows the light, put the player 1 km up in the open
-- sky (host, test only) looking at the horizon, so the sky and the light on the cloud-free scene are in the picture.
local function toSky(phase)
    step(phase .. ": to the open sky", function()
        local p = pc()
        local okP, pawn = pcall(function() return p:K2_GetPawn() end)
        if not (okP and valid(pawn)) then okP, pawn = pcall(function() return p.Pawn end) end
        if not check(okP and valid(pawn), "SKYVIEW %s the player's pawn found", phase) then return end
        local loc = pawn:K2_GetActorLocation()
        local okT = pcall(function() return pawn:K2_TeleportTo({ X = loc.X, Y = loc.Y, Z = loc.Z + 100000 }, { Pitch = 0, Yaw = 0, Roll = 0 }) end)
        pcall(function() p:SetControlRotation({ Pitch = 8, Yaw = 90, Roll = 0 }) end)
        local nl = pawn:K2_GetActorLocation()
        check(okT and nl.Z > loc.Z + 50000, "SKYVIEW %s teleported %.0f -> %.0f cm up", phase, loc.Z, nl.Z)
        return after(1.5), 5, "sky view settle"
    end)
end
-- Bunker's plane intro accepts ENTER only some seconds in (an early press is ignored): press it again every 6 s until the
-- match HUD is up (the clock is a HUD element, so it can't show before that).
local function touchdownRetry(phase, seconds)
    step(phase .. ": touchdown (retrying)", function()
        local pending, sentAt = nil, nil
        local since = os.clock()
        return function()
            local hud = liveHud()
            if hud and not hiddenVis(tonumber(hud:GetVisibility())) then
                S.hudSeen = S.hudSeen or os.clock()
                if os.clock() - S.hudSeen >= 3 then say("TOUCHDOWN %s the match HUD is up after %.0f s", phase, os.clock() - since) return true end
            else S.hudSeen = nil end
            if (not sentAt or os.clock() - sentAt >= 6) and not (pending and not pending()) then
                say("TOUCHDOWN %s requesting Enter", phase)
                pending, sentAt = request("key ENTER"), os.clock()
            end
            return false
        end, seconds, phase .. " touchdown and HUD"
    end)
end
function setMode(phase, value)
    step(phase .. ": setFor mode=" .. value, function()
        local cs = S.core and S.core.settings
        local okS, r, why = pcall(function() return cs.setFor(CLOCK, "mode", value) end)
        check(okS and r == true, "SETFOR %s mode=%s (%s)", phase, value, okS and (r == true and "ok" or tostring(why)) or tostring(r))
    end)
    settleFor(phase .. " mode", 2) -- the mod's watcher polls every 500 ms
end
local function setTod(phase, tod)
    step(phase .. ": Time of Day " .. tod, function()
        local s = sky()
        if not check(s ~= nil, "SKY %s live sky found", phase) then return end
        s["Time of Day"] = tod
        say("FORCE %s Time of Day -> %.2f", phase, tod)
    end)
end

-- Time mode: the clock icon next to HH:MM.
local function timeModeChecks(phase)
    clockShown(phase)
    step(phase .. ": time icon", function()
        local ist = iconState()
        say("ICON %s %s", phase, iconText(ist))
        check(ist.widgets == 1 and ist.drawn, "ICONDRAWN %s the icon is drawn (%s)", phase, iconText(ist))
        S.clockTex = ist.tex
    end)
end

-- Daylight by day: a moon (not the clock's texture), the countdown until dusk matching the sky. The icon says what is
-- coming (daylight story 5): a moon by day, a sun by night.
local function dayChecks(phase)
    step(phase .. ": daylight day wait", function()
        return function()
            local st, d = state(), skyDay()
            return st.drawn and d and d.day and minutesOfText(st.text) ~= nil
        end, 15, phase .. " daylight text by day"
    end)
    step(phase .. ": daylight day check", function()
        local st, d, ist = state(), skyDay(), iconState()
        say("STATE %s %s | sky day=%s minutes=%s | icon %s", phase, stateText(st), tostring(d and d.day), tostring(d and hm(d.minutes)), iconText(ist))
        check(st.widgets == 1, "ONE %s exactly one clock widget (found %d)", phase, st.widgets)
        local got = minutesOfText(st.text)
        check(d ~= nil and d.day and got ~= nil and (got == d.minutes or got == d.minutes + 1), "COUNTDOWN %s text %s is the game time to dusk (sky says %s)", phase, tostring(st.text), d and hm(d.minutes) or "?")
        check(ist.drawn and ist.tex ~= S.clockTex, "MOON %s the icon is drawn and is not the clock's texture (%s vs %s)", phase, tostring(ist.tex), tostring(S.clockTex))
        S.dayTex = ist.tex
    end)
end

-- Just before dusk, then past it: the icon flips to the sun and the countdown wraps to the time to dawn.
local function flipChecks(phase)
    step(phase .. ": near dusk", function()
        local s, d = sky(), skyDay()
        if not check(s ~= nil and d ~= nil, "SKY %s live sky with Dawn/Dusk Time", phase) then return end
        say("SKYTIMES %s dawn=%.2f dusk=%.2f", phase, d.dawn, d.dusk)
        local near = (d.dusk - 4) % 2400 -- 4 units = 2.4 game minutes before dusk
        s["Time of Day"] = near
        say("FORCE %s Time of Day -> %.2f (dusk %.2f)", phase, near, d.dusk)
        S.flip = { sampled = {}, preMin = nil }
        return function()
            local st, d2, ist = state(), skyDay(), iconState()
            if d2 and d2.day and st.drawn then
                local m = minutesOfText(st.text)
                if m then S.flip.preMin = m end
                S.flip.preTex = ist.tex
            end
            return d2 ~= nil and not d2.day and st.drawn
        end, 40, phase .. " the sky reaches dusk"
    end)
    step(phase .. ": flipped wait", function()
        return function()
            local ist = iconState()
            return ist.drawn and ist.tex ~= nil and ist.tex ~= S.flip.preTex
        end, 10, phase .. " the icon changes after dusk"
    end)
    step(phase .. ": flip check", function()
        local st, d, ist = state(), skyDay(), iconState()
        say("STATE %s %s | sky day=%s minutes=%s | icon %s | before the flip: %s %s", phase, stateText(st), tostring(d and d.day), tostring(d and hm(d.minutes)),
            iconText(ist), tostring(S.flip.preMin and hm(S.flip.preMin)), tostring(S.flip.preTex))
        local got = minutesOfText(st.text)
        check(S.flip.preMin ~= nil and S.flip.preMin <= 3, "NEARZERO %s the countdown ran down to %s before the flip", phase, S.flip.preMin and hm(S.flip.preMin) or "?")
        check(d ~= nil and not d.day, "NIGHT %s the sky is past dusk", phase)
        check(ist.drawn and ist.tex ~= S.flip.preTex and ist.tex ~= S.clockTex, "SUN %s the icon changed to a third texture (%s; moon %s, clock %s)", phase, tostring(ist.tex), tostring(S.flip.preTex), tostring(S.clockTex))
        check(got ~= nil and d ~= nil and (got == d.minutes or got == d.minutes + 1 or got == d.minutes - 1), "WRAP %s text %s is the game time to dawn (sky says %s)", phase, tostring(st.text), d and hm(d.minutes) or "?")
        check(got ~= nil and S.flip.preMin ~= nil and got > S.flip.preMin + 30, "WRAPJUMP %s the countdown jumped up at the flip (%s -> %s)", phase, S.flip.preMin and hm(S.flip.preMin) or "?", tostring(st.text))
        S.nightTex = ist.tex
    end)
end

-- What the mod judges "stopped" by, for the log.
local function skyFlags(phase)
    step(phase .. ": sky flags", function()
        local s, g = sky(), FindFirstOf("BP_FirstPersonGameState_C")
        local function read(o, k) local ok, v = pcall(function() return o[k] end) return ok and tostring(v) or "?" end
        say("SKYFLAGS %s animate=%s speed=%s systemTime=%s started=%s", phase, s and read(s, "Animate Time of Day") or "no sky",
            s and read(s, "Time Speed") or "no sky", s and read(s, "Use System Time") or "no sky", valid(g) and read(g, "StartedGame?") or "no game state")
    end)
end

-- Enters the match already in Daylight mode, waiting in the lobby long enough (15 s, over the clock's 10) that a lobby
-- taken for a stopped sky would show in the log, then as long again in the match.
local function enterInDaylight(phase)
    travel(phase, MATCH_MAP, "listen")
    waitWorld(phase, "SmallMap", 150)
    settleFor(phase .. " lobby", 15)
    skyFlags(phase .. "-lobby")
    touchdown(phase)
    waitHud(phase, 90)
    skies(phase)
    settleFor(phase .. " match", 15)
    skyFlags(phase .. "-match")
    step(phase .. ": entry check", function()
        local st, d, ist = state(), skyDay(), iconState()
        say("STATE %s-entry %s | sky day=%s minutes=%s | icon %s", phase, stateText(st), tostring(d and d.day), tostring(d and hm(d.minutes)), iconText(ist))
        local got = minutesOfText(st.text)
        check(st.drawn and ist.drawn and d ~= nil and got ~= nil and (got == d.minutes or got == d.minutes + 1),
            "ENTRY %s 15 s into the match the countdown still shows (%s, sky says %s)", phase, tostring(st.text), d and hm(d.minutes) or "?")
    end)
    shot(phase .. "-entry") -- the moon, by the shot: a texture's name doesn't say which file it is
end

-- Core imports a new texture each time an icon's file changes, so a texture's name only says whether the icon was
-- changed (the same name: not changed), never which icon it is: the shots show that.
-- The clock has fallen back: another icon than the countdown's, beside HH:MM matching the sky.
local function onTime()
    local st, ist = state(), iconState()
    local h, m = skyHms()
    return st.drawn and ist.drawn and ist.tex ~= S.countdownTex and st.text ~= nil and st.text:match("^%d%d:%d%d$") ~= nil and lagging(st.text, h, m), st, ist
end

-- Forces one sky property (host, test only) so there is nothing to count down to, then puts it back. A stopped sky
-- (hold = true) keeps the countdown for 10 s first; equal dawn and dusk switch at once.
local function noCountdown(phase, key, forced, hold)
    step(phase .. ": force", function()
        local s = sky()
        if not check(s ~= nil, "SKY %s live sky found", phase) then return end
        S.saved = s[key]
        S.countdownTex = iconState().tex
        local value = forced
        if value == nil then value = s["Dawn Time"] end
        s[key] = value
        S.forcedAt = os.clock()
        say("FORCE %s %s %s -> %s", phase, key, tostring(S.saved), tostring(value))
    end)
    if hold then
        settleFor(phase .. " short stop", 5)
        step(phase .. ": held", function()
            local ist = iconState()
            check(ist.drawn and ist.tex == S.countdownTex and minutesOfText(state().text) ~= nil, "HOLD %s %.1f s after the stop the countdown's icon is still there (%s)", phase, os.clock() - S.forcedAt, tostring(ist.tex))
        end)
    end
    step(phase .. ": fallback", function()
        local took
        return function()
            if onTime() then took = os.clock() - S.forcedAt end
            if not took then return false end
            local _, st, ist = onTime()
            say("STATE %s %s | icon %s", phase, stateText(st), iconText(ist))
            local inTime
            if hold then inTime = took >= 9 and took <= 14 else inTime = took <= 3 end
            S.fallbackTex = ist.tex
            check(inTime, "STOPPED %s the time %s and another icon after %.1f s", phase, tostring(st.text), took)
            return true
        end, 20, phase .. " the time with another icon"
    end)
    shot(phase)
    step(phase .. ": restore", function()
        local s = sky()
        if not check(s ~= nil, "SKY %s live sky found", phase) then return end
        s[key] = S.saved
        S.restoredAt = os.clock()
        say("RESTORE %s %s -> %s", phase, key, tostring(S.saved))
        return function()
            local st, d, ist = state(), skyDay(), iconState()
            local got = minutesOfText(st.text)
            if not (ist.drawn and ist.tex ~= S.fallbackTex and d and got and math.abs(got - d.minutes) <= 1) then return false end
            check(os.clock() - S.restoredAt <= 3, "RESUMED %s the countdown %s is back after %.1f s (sky says %s)", phase, tostring(st.text), os.clock() - S.restoredAt, hm(d.minutes))
            return true
        end, 10, phase .. " the countdown returns"
    end)
end

-- RealTime mode (daylight story 2), on the host: M:SS from the sky's own settings, its drop against the wall clock, the
-- flip, and the marker while the sky stands still.
-- The sky's units a real second and the half's figures, by the sky's formula (independent of the mod's code).
local function skyReal()
    local s, d = sky(), skyDay()
    if not (s and d) then return nil end
    local span = (d.dusk - d.dawn) % 2400
    if not d.day then span = 2400 - span end
    local length = d.day and s["Day Length"] or s["Night Length"]
    local rate = s["Time Speed"] / 60 * span / length
    local target = d.day and d.dusk or d.dawn
    return { day = d.day, rate = rate, dawn = d.dawn, dusk = d.dusk, span = span, minutes = d.minutes,
             seconds = math.max(1, math.ceil(((target - d.tod) % 2400) / rate - 1e-9)) }
end

local function realTime(phase)
    step(phase .. ": to the morning", function()
        local s, d = sky(), skyDay()
        if not check(s ~= nil and d ~= nil, "SKY %s live sky with Dawn/Dusk Time", phase) then return end
        s["Time of Day"] = (d.dawn + 100) % 2400
        say("FORCE %s Time of Day -> %.2f", phase, s["Time of Day"])
    end)
    setMode(phase, "RealTime")
    step(phase .. ": real day check", function()
        local st, r, ist = state(), skyReal(), iconState()
        local v = secondsOfText(st.text)
        say("STATE %s-day %s | sky day=%s rate=%s seconds=%s | icon %s", phase, stateText(st), tostring(r and r.day), tostring(r and r.rate), tostring(r and ms(r.seconds)), iconText(ist))
        check(r ~= nil and r.day and v ~= nil and math.abs(v - r.seconds) <= 2 and ist.drawn and ist.tex ~= S.clockTex,
            "REALDAY %s text %s is the real time to dusk (sky says %s), beside an icon", phase, tostring(st.text), r and ms(r.seconds) or "?")
    end)
    toSky(phase .. "-day")
    shot(phase .. "-day")
    realDrop(phase, 120)
    step(phase .. ": near dusk", function()
        local s, r = sky(), skyReal()
        if not check(s ~= nil and r ~= nil and r.day, "SKY %s live sky by day", phase) then return end
        s["Time of Day"] = (r.dusk - r.rate * 6) % 2400
        say("FORCE %s Time of Day -> %.2f (6 s before dusk %.2f)", phase, s["Time of Day"], r.dusk)
        local preMin, preTex, zero = nil, nil, false
        return function()
            local st, r2, ist = state(), skyReal(), iconState()
            local v = secondsOfText(st.text)
            if v == 0 then zero = true end
            if r2 and r2.day then
                if v and v <= 10 then preMin, preTex = v, ist.tex end
                return false
            end
            if not (r2 and v and preTex and ist.drawn and ist.tex ~= preTex) then return false end
            say("STATE %s-flip %s | sky seconds=%s | icon %s | before: %s", phase, stateText(st), ms(r2.seconds), iconText(ist), ms(preMin))
            check(not zero and preMin <= 3 and math.abs(v - r2.seconds) <= 2 and math.abs(v - math.ceil(r2.span / r2.rate)) <= 5,
                "REALFLIP %s %s before dusk, then the icon changed and %s of a whole night (sky says %s of %d s), never 0:00", phase, ms(preMin), tostring(st.text), ms(r2.seconds), math.ceil(r2.span / r2.rate))
            return true
        end, 25, phase .. " the flip"
    end)
    toSky(phase .. "-flip")
    shot(phase .. "-flip")
    step(phase .. ": stop the sky", function()
        local s = sky()
        if not check(s ~= nil, "SKY %s live sky found", phase) then return end
        S.saved = s["Animate Time of Day"]
        s["Animate Time of Day"] = false
        local t = os.clock()
        say("FORCE %s Animate Time of Day %s -> false", phase, tostring(S.saved))
        return function()
            local st, r, ist = state(), skyReal(), iconState()
            local got = minutesOfText(tostring(st.text):match("^(%d+:%d%d) ||$"))
            if not (got and r and ist.drawn) then return false end
            check(math.abs(got - r.minutes) <= 1 and os.clock() - t <= 3, "REALPAUSE %s text %s after %.1f s is the game time (sky says %s) with the marker", phase, st.text, os.clock() - t, hm(r.minutes))
            return true
        end, 10, phase .. " the pause marker"
    end)
    shot(phase .. "-stopped")
    step(phase .. ": start the sky", function()
        local s = sky()
        if not check(s ~= nil, "SKY %s live sky found", phase) then return end
        s["Animate Time of Day"] = S.saved
        local t = os.clock()
        say("RESTORE %s Animate Time of Day -> %s", phase, tostring(S.saved))
        return function()
            local st, r = state(), skyReal()
            local v = secondsOfText(st.text)
            if not (v and r and math.abs(v - r.seconds) <= 2) then return false end
            check(os.clock() - t <= 3, "REALRESUME %s the real-time countdown %s is back after %.1f s", phase, st.text, os.clock() - t)
            return true
        end, 10, phase .. " the real countdown returns"
    end)
    -- Long enough after the restart for the measured rate (2 s ignored, 10 s of samples): the clock's RATE line.
    settleFor(phase .. " measure", 15)
end

local function bothModes(phase, mapPart)
    -- Time mode first (the setting's default), then Daylight by setFor, then back to Time.
    timeModeChecks(phase .. "-time")
    shot(phase .. "-time")
    setMode(phase, "Daylight")
    dayChecks(phase .. "-day")
    toSky(phase .. "-day")
    shot(phase .. "-daylight-day")
end

local function buildDaylight()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    notDrawn("menu1")
    setMode("menu1", "Daylight")
    enterInDaylight("d1")
    setMode("d1", "Time")
    bothModes("d1")
    flipChecks("d1")
    toSky("d1-flip")
    shot("d1-daylight-night-flip")
    settleFor("d1-night", 6)
    toSky("d1-later")
    shot("d1-daylight-night-later")
    noCountdown("d1-stopped-animate", "Animate Time of Day", false, true)
    noCountdown("d1-stopped-speed", "Time Speed", 0, true)
    noCountdown("d1-equal-times", "Dusk Time", nil, false)
    realTime("d1-real")
    setMode("d1", "Time")
    timeModeChecks("d1-back")
end

local function buildDaylightBunker()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    travel("b1", BUNKER_MAP, "listen")
    waitWorld("b1", "L_BunkerOne", 200)
    touchdownRetry("b1", 240)
    skies("b1")
    settleFor("b1-load", 30) -- the level is still streaming in and its LOADING overlay covers the HUD in a shot
    skyFlags("b1-match")
    timeModeChecks("b1-time")
    shot("b1-time")
    setMode("b1", "Daylight")
    -- Bunker's sky starts at night: put it at midday (half way between its dawn and dusk) for the by-day checks.
    step("b1: to midday", function()
        local s, d = sky(), skyDay()
        if not check(s ~= nil and d ~= nil, "SKY b1 live sky with Dawn/Dusk Time") then return end
        local mid = (d.dawn + ((d.dusk - d.dawn) % 2400) / 2) % 2400
        s["Time of Day"] = mid
        say("SKYTIMES b1 dawn=%.2f dusk=%.2f; FORCE Time of Day -> %.2f", d.dawn, d.dusk, mid)
    end)
    dayChecks("b1-day")
    toSky("b1-day")
    shot("b1-daylight")
    -- On Bunker only the icon and the countdown following the sky's Time of Day are checked: set the time to night.
    step("b1: to night", function()
        local s, d = sky(), skyDay()
        if not check(s ~= nil and d ~= nil, "SKY b1 live sky with Dawn/Dusk Time") then return end
        local night = (d.dusk + 100) % 2400
        s["Time of Day"] = night
        say("FORCE b1 Time of Day -> %.2f (dusk %.2f)", night, d.dusk)
        return function() local d2 = skyDay() local st = state() return d2 ~= nil and not d2.day and st.drawn end, 10, "b1 night"
    end)
    step("b1: night check", function()
        local st, d, ist = state(), skyDay(), iconState()
        say("STATE b1-night %s | sky day=%s minutes=%s | icon %s", stateText(st), tostring(d and d.day), tostring(d and hm(d.minutes)), iconText(ist))
        local got = minutesOfText(st.text)
        check(d ~= nil and got ~= nil and (got == d.minutes or got == d.minutes + 1 or got == d.minutes - 1), "COUNTDOWN b1-night text %s is the game time to dawn (sky says %s)", tostring(st.text), d and hm(d.minutes) or "?")
        check(ist.drawn and ist.tex ~= S.dayTex and ist.tex ~= S.clockTex, "SUN b1-night the icon is neither the moon nor the clock (%s vs %s)", tostring(ist.tex), tostring(S.dayTex))
    end)
    toSky("b1-night")
    shot("b1-daylight-night")
end

-- ---------------------------------------------------------------- shadow (ticket 3)
-- Tower Island as host, default theme (Nightmare): the drawn shadow is read from the clock's text and icon widgets
-- (alpha 0.85, a brush to draw on the icon), then three scenes behind the top-right corner (bright sky, white overcast,
-- snow on the ground), each shot twice without moving the camera: "-with" as the mod draws it, "-without" with the two
-- widgets' shadow alpha set to 0 (the widgets as they were before the change), then restored. The sky's time is frozen.
-- The shots are taken after the parachute has landed (the game keeps turning the camera before that), in a 1280x800
-- window (the VM's default window draws the 1-unit shadow under half a pixel wide).
local SHADOW_A = 0.85
local function shadowAlphas()
    local w, i = clockWidgets(), iconWidget()
    local okT, t = pcall(function() return w.Text.ShadowColorAndOpacity.A end)
    local okI, a = pcall(function() return i.Shadow.ColorAndOpacity.A end)
    return okT and type(t) == "number" and t or nil, okI and type(a) == "number" and a or nil
end
local function alphasAre(want)
    local t, i = shadowAlphas()
    return t ~= nil and i ~= nil and math.abs(t - want) < 0.01 and math.abs(i - want) < 0.01, t, i
end
local function setShadows(a)
    local w, i = clockWidgets(), iconWidget()
    local c = { R = 0, G = 0, B = 0, A = a }
    local okT = pcall(function() w.Text:SetShadowColorAndOpacity(c) end)
    local okI = pcall(function() i.Shadow:SetColorAndOpacity(c) end)
    return okT and okI
end

local function drawnShadow(phase)
    step(phase .. ": drawn shadow", function()
        local w, i = clockWidgets(), iconWidget()
        local t, a = shadowAlphas()
        local okO, ox, oy = pcall(function() local o = w.Text.ShadowOffset return o.X, o.Y end)
        check(t ~= nil and math.abs(t - SHADOW_A) < 0.01 and okO and (ox ~= 0 or oy ~= 0),
            "SHADOW %s text: shadow alpha %s, offset %s,%s", phase, tostring(t), tostring(okO and ox), tostring(okO and oy))
        local okB, tex, vis = pcall(function() return i.Shadow.Brush.ResourceObject, tonumber(i.Shadow:GetVisibility()) end)
        check(a ~= nil and math.abs(a - SHADOW_A) < 0.01 and okB and valid(tex) and not hiddenVis(vis),
            "SHADOW %s icon: shadow alpha %s, texture %s, visibility %s", phase, tostring(a), okB and valid(tex) and pathOf(tex) or "none", tostring(okB and vis))
    end)
end

local function withAndWithout(scene)
    step(scene .. ": clock on screen", function()
        local st = state()
        local ok, pitch, yaw = pcall(function() local r = pc().PlayerCameraManager:GetCameraRotation() return r.Pitch, r.Yaw end)
        check(st.drawn and iconState().drawn, "DRAWN %s the clock and icon are on the HUD (%s); camera pitch %.0f yaw %.0f",
            scene, stateText(st), ok and pitch or -999, ok and yaw or -999)
    end)
    shot(scene .. "-with")
    step(scene .. ": shadow off", function()
        local set = setShadows(0)
        local t = os.clock()
        return function()
            if os.clock() - t < 1.5 then return false end
            local same, ta, ia = alphasAre(0)
            check(set and same, "WITHOUT %s text alpha %s, icon alpha %s", scene, tostring(ta), tostring(ia))
            return true
        end, 10, scene .. " shadow off"
    end)
    shot(scene .. "-without")
    step(scene .. ": shadow back", function()
        local set = setShadows(SHADOW_A)
        local same, ta, ia = alphasAre(SHADOW_A)
        check(set and same, "RESTORED %s text alpha %s, icon alpha %s", scene, tostring(ta), tostring(ia))
    end)
end

-- Weather and time for a scene (host, test only). UDW drives the cloud cover, fog and snow: set as manual overrides.
local function weather(scene, tod, coverage, fog, snow)
    step(scene .. ": weather", function()
        local s, u = sky(), FindFirstOf("Ultra_Dynamic_Weather_C")
        if not check(s ~= nil and valid(u), "WEATHER %s live sky and weather found", scene) then return end
        local ok, err = pcall(function()
            s["Animate Time of Day"] = false
            s["Time of Day"] = tod
            s["Cloud Coverage"] = coverage
            for key, v in pairs({ ["Cloud Coverage"] = coverage, ["Fog"] = fog, ["Material Snow Coverage"] = snow, ["Snow"] = 0.0 }) do
                u[key .. " - Manual Override"] = true
                u[key] = v
            end
        end)
        check(ok, "WEATHER %s time %.0f, cloud %.0f, fog %.0f, ground snow %.0f (%s)", scene, tod, coverage, fog, snow, ok and "ok" or tostring(err))
    end)
end

local function pawn()
    local p = pc()
    local okP, w = pcall(function() return p.Pawn end)
    return okP and valid(w) and w or nil
end

-- Waits until the parachute has landed: the pawn walking and at one height for 5 s, with the clock on the HUD, and far
-- below where the match began (it walks inside the plane before the jump).
local function landed()
    step("shadow: landed", function()
        local z, since, top
        return function()
            local w = pawn()
            if not w then return false end
            local ok, mode, at = pcall(function() return tonumber(w.CharacterMovement.MovementMode), w:K2_GetActorLocation().Z end)
            if ok then top = math.max(top or at, at) end
            if not (ok and mode == 1 and top - at > 10000 and state().drawn) then z = nil return false end
            if not z or math.abs(at - z) > 20 then z, since = at, os.clock() return false end
            if os.clock() - since < 5 then return false end
            say("LANDED at Z %.0f", at)
            return true
        end, 240, "the parachute lands"
    end)
end

local function turn(pitch, yaw) return pcall(function() pc():SetControlRotation({ Pitch = pitch, Yaw = yaw, Roll = 0 }) end) end

-- Turns the camera so the sun is behind the clock: the clock's place on the screen is known (top-right, GAP from both
-- edges), so search for the pitch and yaw that project the sun's direction there.
local function aimSunAtClock()
    step("sky: aim", function()
        local ok, err = pcall(function()
            local r = sky().Sun:K2_GetComponentRotation()
            local sunPitch, sunYaw = math.rad(-r.Pitch), math.rad(r.Yaw + 180)
            local w, hud = select(2, state())
            local ds = w:GetDesiredSize()
            local world = hud:GetWorld()
            local vp, scale = WLL():GetViewportSize(world), WLL():GetViewportScale(world)
            local cw, ch = vp.X / scale, vp.Y / scale
            local half = math.tan(math.rad(pc().PlayerCameraManager:GetFOVAngle()) / 2)
            local wantX = ((cw - GAP - ds.X / 2) / cw * 2 - 1) * half
            local wantY = (1 - (GAP + ds.Y / 2) / ch * 2) * half * ch / cw
            local s1, s2, s3 = math.cos(sunPitch) * math.cos(sunYaw), math.cos(sunPitch) * math.sin(sunYaw), math.sin(sunPitch)
            local best, bp, by = math.huge, 0, 0
            for p = -20, 80 do
                for dy = -150, 0 do
                    local pr, yr = math.rad(p), sunYaw + math.rad(dy)
                    local f = s1 * math.cos(pr) * math.cos(yr) + s2 * math.cos(pr) * math.sin(yr) + s3 * math.sin(pr)
                    if f > 0.3 then
                        local x = (-s1 * math.sin(yr) + s2 * math.cos(yr)) / f
                        local y = (-s1 * math.sin(pr) * math.cos(yr) - s2 * math.sin(pr) * math.sin(yr) + s3 * math.cos(pr)) / f
                        local e = (x - wantX) ^ 2 + (y - wantY) ^ 2
                        if e < best then best, bp, by = e, p, math.deg(yr) end
                    end
                end
            end
            turn(bp, by)
            say("AIM sky: sun pitch %.0f yaw %.0f, camera pitch %.0f yaw %.0f, fov %.0f (error %.3f)", math.deg(sunPitch), math.deg(sunYaw), bp, by,
                pc().PlayerCameraManager:GetFOVAngle(), math.sqrt(best))
            assert(best < 0.01, "no camera angle puts the sun behind the clock")
        end)
        check(ok, "AIM sky the sun is behind the clock (%s)", ok and "ok" or tostring(err))
    end)
end

local function buildShadow()
    waitWorld("menu1", "NewMainMenu", 120)
    waitHud("menu1", 60)
    enterMatch("match1")
    weather("sky", 900.0, 0.0, 0.0, 1.0)
    settleFor("match1 time", 2) -- the clock reads the frozen time at its next tick
    clockShown("match1")
    step("match1: icon drawn", function() return function() return iconState().drawn end, 15, "the icon is drawn" end)
    drawnShadow("match1")
    landed()
    step("shadow: window", function()
        local ok, err = pcall(function()
            StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):ExecuteConsoleCommand(pc():GetWorld(), "r.SetRes 1280x800wf", pc())
        end)
        check(ok, "WINDOW 1280x800 (%s)", ok and "ok" or tostring(err))
    end)
    -- A new match shows the objective banner and maybe the "preparing shaders" overlay: wait them out.
    settleFor("shadow window", 20)
    -- (a) bright sky: the sun itself behind the clock.
    aimSunAtClock()
    settleFor("sky", 8)
    withAndWithout("sky")
    -- (b) white overcast: full cloud and thick fog
    weather("overcast", 1200.0, 10.0, 8.0, 1.0)
    step("overcast: aim", function() turn(25, 90) end)
    settleFor("overcast", 20)
    withAndWithout("overcast")
    -- (c) snow: look down from where it stands, so the snow on the ground fills the frame.
    weather("snow", 1200.0, 0.0, 0.0, 1.0)
    step("snow: aim", function() check(turn(-50, 90), "AIM snow the camera looks down") end)
    settleFor("snow", 15)
    withAndWithout("snow")
end

local build = ({ cost = buildCost, shadow = buildShadow, ["pair-client"] = buildPairClient, match = buildMatch, step5 = buildStep5, rebuild = buildRebuild, ["no-core"] = buildNoClock,
                 ["old-core"] = buildNoClock, measure = buildMeasure, speed = buildSpeed,
                 daylight = buildDaylight, ["daylight-bunker"] = buildDaylightBunker })[SCENARIO]
if not build then
    say("END result=FAIL checks=0 failures=1 reason=unknown-scenario %s", SCENARIO)
    return
end
build()
-- The daylight and pair-client scenarios change the clock's mode through core.settings, so the driver connects as a
-- dependent of its own (the other scenarios never connect: no-core and old-core run without it).
if SCENARIO == "daylight" or SCENARIO == "daylight-bunker" or SCENARIO == "pair-client" then
    local modsRoot = scriptDir:match("^(.*)[/\\][^/\\]+[/\\][Ss]cripts$") or "."
    package.path = package.path .. ";" .. modsRoot .. "/" .. CORE .. "/Scripts/?.lua"
    local okC, client = pcall(require, CORE:lower() .. ".client")
    if not okC then
        say("END result=FAIL checks=0 failures=1 reason=no-core %s is not installed", CORE)
        return
    end
    client.connect{ mod = ME, need = ">=0.9.0", onReady = function(core) S.core = core; say("CORE ready") end, onFail = function() say("CORE failed") end }
end
-- A game-thread loop (never LoopAsync + ExecuteInGameThread: the pinned UE4SS can lose those callbacks).
local runner
local okL, res = pcall(LoopInGameThreadWithDelay, 250, function()
    tick()
    if finished and runner then pcall(CancelDelayedAction, runner); runner = nil end
end)
if okL then runner = res else say("END result=FAIL checks=0 failures=1 reason=loop %s", tostring(res)) end
say("LOADED %d steps", #steps)
