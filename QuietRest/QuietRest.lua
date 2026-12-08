-- Quiet Rest: stand in your Cozy Sleeping Bag and keep still, and after a little while the camera drifts slowly
-- round your character, like a pause screen. A move, a key, a click, a fight or stepping out of the bag ends it, and
-- the camera flies back to where it was.
--
-- Where it comes from (WoW Forever 1.60.1; the client's own tables on wago.tools, build 1.60.1.71139):
--  * the bag: the Cozy Sleeping Bag (item 211527) casts Unroll Bag (spell 429961), which puts the bag on the ground
--    for 20 minutes as a small area. Standing in it gives Well-Rested Tracking Aura (429960: no end, not on the buff
--    bar), which adds a stack of Well-Rested (429959) each minute, up to 3. So "in the bag" is: that aura is on you.
--    Whether the game lists a buff-bar-hidden aura to addons isn't known until it's tried, so until it has been seen
--    once, the spot where this character unrolled its bag stands in for it: within 3 yards, for its 20 minutes.
--  * the camera: the game's camera keys as functions (MoveViewLeftStart and the rest, each with a speed), and a
--    saved view: SaveView as it starts, SetView to fly back. The slot is the one the game is already in (cameraView,
--    5 here), so no other saved view is touched. A view change can reset the camera's following style (DialogueUI's
--    notes), so cameraSmoothStyle and cameraSmoothTrackingStyle are put back as they were.
--  * the look: Fishdex's cinematic view (another author's fishing addon; its approach copied, nothing of it used):
--    the interface fades out over 0.6 seconds while thin black bars fade in top and bottom (8.5% of the screen's
--    height each), the minimap (drawn apart, deaf to the interface's fade) is hidden, and it all fades back the
--    same way. Fishdex leaves the camera alone; the drift is Quiet Rest's own. Its catch feed too: lines that fade
--    in at the bottom, over the faded interface, and out again. Here: each Well-Rested stack as you gain it, and what
--    your party says and who whispers you, so the view can stay on while you read them.
--  * keys: a frame that hears every key and passes it on (SetPropagateKeyboardInput), shown only while you're in
--    the bag. The mouse and a gamepad are read, never caught: the cursor, the buttons, C_GamePad's sticks.
local TITLE = "Quiet Rest"
local ICON = "Interface\\Icons\\Spell_Nature_Sleep"

local TRACKING = 429960 -- Well-Rested Tracking Aura: on you while you stand in an unrolled bag
local UNROLL = 429961   -- Unroll Bag, the Cozy Sleeping Bag's spell
local BAG_LIFE = 20 * 60
local NEAR = 3          -- yards from where it was unrolled, while the aura hasn't been seen

local DELAY = 10        -- seconds of keeping still before it drifts
local TRY_DELAY = 3     -- the same for "Try it"
local TRY_WAIT = 30     -- "Try it" gives up after this long without 3 still seconds

-- The drift: a slow turn round the character, a gentle rise and fall, a little out and back in.
local YAW = 6           -- degrees a second: a whole turn a minute
local PITCH = 1.5       -- degrees a second at most; tilts up to about 12 degrees and back, every 26 seconds
local PITCH_PERIOD = 26
local ZOOM = 0.25       -- yards a second at most; out up to about 3 yards and back, every 38 seconds
local ZOOM_PERIOD = 38
local EASE = 4          -- seconds to come up to speed
local LOOK_FADE = 0.6    -- seconds for the interface to fade out, and back (Fishdex's)
local BAR = 0.085       -- each black bar's height, of the screen's

local issecret = issecretvalue or function() return false end
local abs, sin, pi, min, max = math.abs, math.sin, math.pi, math.min, math.max

-- What a game function says, or nil when it isn't there, fails, or keeps the answer secret
local function Ask(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, ...)
    if not ok or issecret(a) then return nil end
    return a
end

local function Print(msg)
    QuietKit.Print(TITLE, msg)
end

-- ---------- saved ----------
-- QuietRestDB (account): { off = true, delay = seconds, keepUI = true (don't hide the interface), noBars = true,
--   noChat = true (no party chat or whispers in the feed),
--   auraSeen = true (the bag's aura has shown up once: it alone says "in the bag" from then on) }
local function DB()
    QuietRestDB = QuietRestDB or {}
    return QuietRestDB
end

local function Delay()
    local d = tonumber(DB().delay)
    if not d or d < 1 then return DELAY end
    return d
end

-- ---------- in the bag ----------
local function HasAura(spellID)
    local A = C_UnitAuras
    if not (A and A.GetPlayerAuraBySpellID) then return false end
    local ok, aura = pcall(A.GetPlayerAuraBySpellID, spellID)
    return ok and type(aura) == "table"
end

-- x, y, instance; nil where the game doesn't say (in an instance, or secret)
local function Where()
    local ok, y, x, _, instance = pcall(UnitPosition, "player")
    if not ok or issecret(x) or issecret(y) or type(x) ~= "number" or type(y) ~= "number" then return nil end
    return x, y, instance
end

local bag -- where this character last unrolled its bag: { x, y, instance, ends }

local function NearBag()
    if not bag or GetTime() > bag.ends then return false end
    local x, y, instance = Where()
    if not x or instance ~= bag.instance then return false end
    local dx, dy = x - bag.x, y - bag.y
    return dx * dx + dy * dy <= NEAR * NEAR
end

-- "aura", "spot" or nil
local function InBag()
    if HasAura(TRACKING) then
        DB().auraSeen = true
        return "aura"
    end
    if DB().auraSeen then return nil end
    return NearBag() and "spot" or nil
end

-- Nothing going on that a drifting camera would get in the way of
local function Calm()
    if Ask(InCombatLockdown) or Ask(UnitAffectingCombat, "player") then return false end
    if Ask(IsPlayerMoving) or (Ask(GetUnitSpeed, "player") or 0) > 0 then return false end
    if Ask(IsMounted) or Ask(UnitIsDeadOrGhost, "player") or Ask(UnitOnTaxi, "player") then return false end
    if Ask(UnitCastingInfo, "player") or Ask(UnitChannelInfo, "player") then return false end
    if Ask(IsMouselooking) or Ask(InCinematic) or Ask(IsInCinematicScene) then return false end
    if MovieFrame and MovieFrame:IsShown() then return false end
    return true
end

-- ---------- hands: the mouse and a gamepad, read without catching them ----------
local MOUSE = { "LeftButton", "RightButton", "MiddleButton", "Button4", "Button5" }
local cursorX, cursorY

local function Hands()
    local ok, x, y = pcall(GetCursorPosition)
    if ok and type(x) == "number" and type(y) == "number" then
        local moved = cursorX and (abs(x - cursorX) + abs(y - cursorY)) > 6
        cursorX, cursorY = x, y
        if moved then return true end
    end
    for _, button in ipairs(MOUSE) do
        if Ask(IsMouseButtonDown, button) then return true end
    end
    local G = C_GamePad
    if G and G.GetDeviceMappedState and Ask(G.IsEnabled) then
        local id = Ask(G.GetCombinedDeviceID) or Ask(G.GetActiveDeviceID)
        local state = id and Ask(G.GetDeviceMappedState, id)
        if type(state) == "table" then
            for _, stick in ipairs(state.sticks or {}) do
                if type(stick) == "table" and (tonumber(stick.len) or 0) > 0.25 then return true end
            end
            for _, down in ipairs(state.buttons or {}) do
                if down == true then return true end
            end
        end
    end
    return false
end

-- ---------- the camera ----------
local function Number(cvar, fallback)
    local v = tonumber(Ask(GetCVar, cvar))
    if not v or v <= 0 then return fallback end
    return v
end

-- One way to move the camera, both directions: speed > 0 the first, < 0 the second, 0 still
local function Axis(upStart, upStop, downStart, downStop)
    return { upStart = upStart, upStop = upStop, downStart = downStart, downStop = downStop, speed = 0 }
end
local yaw = Axis(MoveViewLeftStart, MoveViewLeftStop, MoveViewRightStart, MoveViewRightStop)
local pitch = Axis(MoveViewUpStart, MoveViewUpStop, MoveViewDownStart, MoveViewDownStop)
local zoom = Axis(MoveViewOutStart, MoveViewOutStop, MoveViewInStart, MoveViewInStop)
local AXES = { yaw, pitch, zoom }

local function Push(axis, speed)
    local was = axis.speed
    if speed == was then return end
    -- (small changes wait: the camera needn't hear every frame)
    if speed ~= 0 and was ~= 0 and (speed > 0) == (was > 0) and abs(speed - was) < abs(was) * 0.02 then return end
    if was > 0 and speed <= 0 then pcall(axis.upStop) end
    if was < 0 and speed >= 0 then pcall(axis.downStop) end
    if speed > 0 then pcall(axis.upStart, speed) end
    if speed < 0 then pcall(axis.downStart, -speed) end
    axis.speed = speed
end

local function StillAll()
    for _, axis in ipairs(AXES) do
        pcall(axis.upStop)
        pcall(axis.downStop)
        axis.speed = 0
    end
end

local function Smooth(f)
    f = min(1, max(0, f))
    return f * f * (3 - 2 * f)
end

local STYLES = { "cameraSmoothStyle", "cameraSmoothTrackingStyle" }

-- ---------- the look: the interface away, black bars in (Fishdex's cinematic view) ----------
local overlay = CreateFrame("Frame", nil, UIParent)
overlay:SetAllPoints(UIParent)
overlay:SetFrameStrata("BACKGROUND")
overlay:EnableMouse(false)
overlay:SetAlpha(0)
overlay:Hide()
if overlay.SetIgnoreParentAlpha then overlay:SetIgnoreParentAlpha(true) end

local function Bar(side)
    local bar = overlay:CreateTexture(nil, "BACKGROUND")
    bar:SetColorTexture(0, 0, 0, 1)
    bar:SetPoint(side .. "LEFT", overlay, side .. "LEFT")
    bar:SetPoint(side .. "RIGHT", overlay, side .. "RIGHT")
    return bar
end
local topBar, bottomBar = Bar("TOP"), Bar("BOTTOM")

-- ---------- the feed: lines at the bottom, over the faded interface (Fishdex's catch feed) ----------
local ROW_LIFE, CHAT_LIFE, MAX_ROWS, ROW_WIDTH = 7, 12, 5, 600
local feed = CreateFrame("Frame", nil, overlay)
feed:SetFrameStrata("HIGH")
feed:SetSize(10, 10)
feed:EnableMouse(false)
local spare, rows, barHeight = {}, {}, 0

local function NewRow()
    local row = CreateFrame("Frame", nil, feed)
    row:EnableMouse(false)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(26, 26)
    row.icon:SetPoint("TOPLEFT", 0, -2)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.border = row:CreateTexture(nil, "BACKGROUND")
    row.border:SetColorTexture(0, 0, 0, 0.9)
    row.border:SetPoint("TOPLEFT", row.icon, -1, 1)
    row.border:SetPoint("BOTTOMRIGHT", row.icon, 1, -1)
    row.text = row:CreateFontString(nil, "OVERLAY")
    row.text:SetFont("Fonts\\FRIZQT__.TTF", 15, "OUTLINE")
    row.text:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, -5)
    row.text:SetJustifyH("LEFT")
    return row
end

-- The newest at the bottom, just above the bar; the older ones above it
local function Layout()
    local y = (DB().noBars and 0 or barHeight) + 46
    for i = #rows, 1, -1 do
        local row = rows[i]
        row:ClearAllPoints()
        row:SetPoint("BOTTOM", overlay, "BOTTOM", 0, y)
        y = y + row:GetHeight() + 4
    end
end

local function AddRow(icon, text, r, g, b, life)
    local row
    if #rows >= MAX_ROWS then
        row = table.remove(rows, 1)
    else
        row = table.remove(spare) or NewRow()
    end
    row.icon:SetTexture(icon)
    row.text:SetWidth(ROW_WIDTH)
    row.text:SetText(text)
    row.text:SetTextColor(r or 1, g or 1, b or 1)
    local w = row.text.GetUnboundedStringWidth and row.text:GetUnboundedStringWidth() or row.text:GetStringWidth()
    w = min(ROW_WIDTH, math.ceil(tonumber(w) or ROW_WIDTH))
    row.text:SetWidth(w)
    row:SetSize(26 + 8 + w, max(30, (tonumber(row.text:GetStringHeight()) or 15) + 10))
    row.born, row.life = GetTime(), life or ROW_LIFE
    row:SetAlpha(0)
    row:Show()
    rows[#rows + 1] = row
    Layout()
end

local function ClearRows()
    for i = #rows, 1, -1 do
        local row = table.remove(rows, i)
        row:Hide()
        spare[#spare + 1] = row
    end
end

-- (in over 0.3 seconds, out over the last one)
feed:SetScript("OnUpdate", function()
    local now = GetTime()
    for i = #rows, 1, -1 do
        local row = rows[i]
        local age = now - row.born
        if age > row.life + 1 then
            table.remove(rows, i)
            row:Hide()
            spare[#spare + 1] = row
            Layout()
        elseif age > row.life then
            row:SetAlpha(1 - (age - row.life))
        elseif age < 0.3 then
            row:SetAlpha(age / 0.3)
        else
            row:SetAlpha(1)
        end
    end
end)

-- level: 0 the usual interface, 1 the whole look; alpha: the interface's own before it went; hideUI and minimap:
-- what this time took away
local look = { level = 0, target = 0, alpha = 1, hideUI = false, minimap = false }
local fader = CreateFrame("Frame")
fader:Hide()

local function ShowLevel()
    if look.hideUI then UIParent:SetAlpha(look.alpha * (1 - look.level)) end
    overlay:SetAlpha(look.level)
end

local function LookDone()
    look.level, look.target = 0, 0
    ShowLevel()
    look.hideUI = false
    ClearRows()
    overlay:Hide()
    if look.minimap then
        look.minimap = false
        if Minimap then pcall(Minimap.Show, Minimap) end
    end
    fader:Hide()
end

local function LookIn()
    if look.level <= 0 then
        look.alpha = UIParent:GetAlpha() or 1
        if look.alpha <= 0.05 then look.alpha = 1 end
        look.hideUI = not DB().keepUI
        local h = math.floor((UIParent:GetHeight() or 768) * BAR + 0.5)
        barHeight = h
        topBar:SetHeight(h)
        bottomBar:SetHeight(h)
        topBar:SetShown(not DB().noBars)
        bottomBar:SetShown(not DB().noBars)
        if look.hideUI and Minimap and Minimap:IsShown() and pcall(Minimap.Hide, Minimap) then look.minimap = true end
        overlay:Show()
    end
    look.target = 1
    fader:Show()
end

local function LookOut(atOnce)
    if look.level <= 0 and look.target <= 0 then return end
    look.target = 0
    if atOnce then LookDone() else fader:Show() end
end

fader:SetScript("OnUpdate", function(_, elapsed)
    local step = elapsed / LOOK_FADE
    if look.target > look.level then
        look.level = min(look.target, look.level + step)
    else
        look.level = max(look.target, look.level - step)
        if look.level <= 0 then
            LookDone()
            return
        end
    end
    ShowLevel()
    if look.level == look.target then fader:Hide() end
end)

-- ---------- in the feed: Well-Rested stacks as they come ----------
local WELL_RESTED, WELL_RESTED_MOST, WELL_RESTED_ICON = 429959, 3, 132802
local stacks -- Well-Rested's stacks when last looked (0: none), so only a gain makes a line

local function ReadStacks()
    local A = C_UnitAuras
    if not (A and A.GetPlayerAuraBySpellID) then return nil end
    local ok, aura = pcall(A.GetPlayerAuraBySpellID, WELL_RESTED)
    if not ok then return nil end
    if type(aura) ~= "table" then return 0 end
    local n, icon = aura.applications, aura.icon
    if issecret(n) or issecret(icon) then return nil end
    return max(tonumber(n) or 1, 1), icon
end

local function NoteStacks()
    local n, icon = ReadStacks()
    if n == nil then return end
    if stacks and n > stacks and look.target > 0 then
        local text = "Well-Rested " .. n .. " of " .. WELL_RESTED_MOST .. ": " .. n .. "% more experience"
        if n >= WELL_RESTED_MOST then text = text .. " (the most)" end
        AddRow(icon or WELL_RESTED_ICON, text, 1, 0.82, 0.3)
    end
    stacks = n
end

-- ---------- in the feed: party chat and whispers, so they don't end the view ----------
local CHAT = {
    CHAT_MSG_PARTY = "party", CHAT_MSG_PARTY_LEADER = "party", CHAT_MSG_RAID = "raid",
    CHAT_MSG_RAID_LEADER = "raid", CHAT_MSG_INSTANCE_CHAT = "group", CHAT_MSG_INSTANCE_CHAT_LEADER = "group",
    CHAT_MSG_WHISPER = "whisper", CHAT_MSG_BN_WHISPER = "whisper",
}
local CHAT_ICON = { whisper = "Interface\\Icons\\INV_Letter_15" }
local CHAT_COLOR = { whisper = { 1, 0.5, 1 }, party = { 0.67, 0.67, 1 }, raid = { 1, 0.5, 0 }, group = { 1, 0.5, 0 } }

local function ShowChat(event, msg, sender)
    if look.target <= 0 or not look.hideUI or DB().noChat then return end
    if type(msg) ~= "string" or issecret(msg) or issecret(sender) then return end
    local kind = CHAT[event]
    local who = type(sender) == "string" and sender ~= "" and sender or "?"
    -- (a Battle.net name is a code the font turns into the name: left whole)
    if event ~= "CHAT_MSG_BN_WHISPER" then who = (who:gsub("%-.*$", "")) end
    if #msg > 240 then msg = msg:sub(1, 237) .. "..." end
    local text = kind == "whisper" and (who .. " whispers: " .. msg) or (who .. " (" .. kind .. "): " .. msg)
    local info = ChatTypeInfo and ChatTypeInfo[event:sub(10)]
    local c = CHAT_COLOR[kind]
    local r, g, b = c[1], c[2], c[3]
    if type(info) == "table" and type(info.r) == "number" then r, g, b = info.r, info.g, info.b end
    AddRow(CHAT_ICON[kind] or "Interface\\Icons\\INV_Misc_Note_01", text, r, g, b, CHAT_LIFE)
end

local drift -- while it drifts: { started, slot, styles = { cvar = value }, speeds = { yaw, pitch, zoom } }

-- The saved view to keep the camera in: the one the game is in (2-5 can be saved), else 5
local function Slot()
    local v = tonumber(Ask(GetCVar, "cameraView"))
    if v and v >= 2 and v <= 5 then return v end
    return 5
end

local function PutStylesBack(styles)
    for cvar, value in pairs(styles) do
        if Ask(GetCVar, cvar) ~= value then pcall(SetCVar, cvar, value) end
    end
end

local function Start(now)
    if drift then return end
    local d = { started = now, slot = Slot(), styles = {} }
    for _, cvar in ipairs(STYLES) do d.styles[cvar] = Ask(GetCVar, cvar) end
    if not pcall(SaveView, d.slot) then return end
    -- (the game's speeds are multiples of its own camera-key speeds: degrees and yards a second)
    d.speeds = {
        yaw = YAW / Number("cameraYawMoveSpeed", 180),
        pitch = PITCH / Number("cameraPitchMoveSpeed", 90),
        zoom = ZOOM / Number("cameraZoomSpeed", 20),
    }
    drift = d
    LookIn()
end

-- The camera back where it was, and the interface (at once: leaving the world)
local function Stop(atOnce)
    local d = drift
    if not d then return end
    drift = nil
    StillAll()
    pcall(SetView, d.slot)
    PutStylesBack(d.styles)
    C_Timer.After(0.5, function() PutStylesBack(d.styles) end)
    LookOut(atOnce)
end

local function Drift(now)
    local d = drift
    local t = now - d.started
    local ease = Smooth(t / EASE)
    Push(yaw, d.speeds.yaw * ease)
    Push(pitch, d.speeds.pitch * ease * sin(2 * pi * t / PITCH_PERIOD))
    Push(zoom, d.speeds.zoom * ease * sin(2 * pi * t / ZOOM_PERIOD))
end

-- ---------- watching, while in the bag ----------
local watch = CreateFrame("Frame", "QuietRestWatch")
watch:Hide()
local stillSince = 0 -- when the last key, click or move was
local trying         -- "Try it": { until } while it waits for its first drift, or drifts
local sinceCheck = 0

local function Stir()
    stillSince = GetTime()
    if drift then
        Stop()
        trying = nil
    end
end

-- Keys: heard and passed on to the game. Without the passing on the frame would keep them, so it only listens
-- once the game has said it passes them (it can't be asked to in a fight).
local function ListenToKeys()
    if not Ask(InCombatLockdown) then pcall(watch.SetPropagateKeyboardInput, watch, true) end
    watch:EnableKeyboard(Ask(watch.GetPropagateKeyboardInput, watch) == true)
end
watch:SetScript("OnKeyDown", function(_, key)
    if key ~= "PRINTSCREEN" then Stir() end -- (a screenshot of the view is fine)
end)

local function Watching()
    return trying ~= nil or (not DB().off and InBag() ~= nil)
end

local function Check()
    if Watching() then
        if not watch:IsShown() then
            stillSince = GetTime()
            cursorX = nil
            ListenToKeys()
            watch:Show()
        end
    elseif watch:IsShown() then
        Stop()
        watch:Hide()
    end
end

watch:SetScript("OnUpdate", function(_, elapsed)
    local now = GetTime()
    sinceCheck = sinceCheck + elapsed
    if sinceCheck >= 0.25 then
        sinceCheck = 0
        if trying and not drift and now > trying.ends then trying = nil end
        if not Watching() then
            Check()
            return
        end
    end
    if Hands() or not Calm() then Stir() end
    if drift then
        Drift(now)
    elseif now - stillSince >= (trying and TRY_DELAY or Delay()) then
        Start(now)
    end
end)

-- "Try it": a drift here and now, after a few still seconds
local function Try()
    trying = { ends = GetTime() + TRY_WAIT }
    Check()
    stillSince = GetTime()
    Print("Let go of the mouse and keys: the camera drifts in " .. TRY_DELAY .. " seconds. Anything you press ends it.")
end

-- ---------- settings ----------
local function SetOn(on)
    DB().off = not on or nil
    Check()
    QuietKit.Refresh("quietrest")
end

local function SetDelay(seconds)
    DB().delay = seconds
    QuietKit.Refresh("quietrest")
end

local function How()
    return "Unroll your Cozy Sleeping Bag, stand in it and let go of the keys. After " .. Delay() .. " seconds the "
        .. "camera drifts round you; move, press a key or click and it's back where it was."
end

QuietKit.Register({
    key = "quietrest",
    saved = "QuietRestDB",
    title = TITLE,
    icon = ICON,
    about = "In your sleeping bag, keep still: the camera drifts slowly round your character, like a pause screen.",
    how = How,
    command = "/qrest",
    db = DB,
    news = { version = "0.2.0", text = "While the camera drifts: each Well-Rested stack as you gain it, and party "
        .. "chat and whispers at the bottom of the screen, without ending the view." },
    items = {
        {
            label = "Drift the camera in my sleeping bag",
            tip = "A move, a key, a click, a fight or stepping out of the bag ends it, and the camera is back where "
                .. "it was.",
            get = function() return not DB().off end,
            set = SetOn,
        },
        {
            label = "Start after keeping still for",
            tip = "Seconds in the bag without a key, a click or a move.",
            min = 5, max = 120, step = 5,
            get = Delay,
            set = SetDelay,
            format = function(v) return v .. " seconds" end,
        },
        {
            label = "Hide the interface while it drifts",
            tip = "Only the world and your character, as on a pause screen (and no minimap). It's back with the "
                .. "camera.",
            get = function() return not DB().keepUI end,
            set = function(on) DB().keepUI = not on or nil end,
        },
        {
            label = "Black bars top and bottom",
            tip = "Thin film bars, as in Fishdex's cinematic view.",
            get = function() return not DB().noBars end,
            set = function(on) DB().noBars = not on or nil end,
        },
        {
            label = "Party chat and whispers on screen",
            tip = "While the interface is away, what your party says and who whispers you shows at the bottom for "
                .. CHAT_LIFE .. " seconds, and the view stays on.",
            get = function() return not DB().noChat end,
            set = function(on) DB().noChat = not on or nil end,
        },
        {
            label = "Try it here, without the bag",
            tip = "Let go of the mouse and keys: it drifts after " .. TRY_DELAY .. " seconds. Anything you press "
                .. "ends it.",
            text = "Try it",
            run = Try,
        },
    },
})

-- ---------- /qrest ----------
local function Status()
    local where = InBag()
    if DB().off then
        Print("Off. /qrest on turns it on.")
    elseif where then
        Print("You're in your sleeping bag: keep still " .. Delay() .. " seconds and the camera drifts.")
        if where == "spot" then
            Print("(Known from where you unrolled it: the bag's own aura hasn't shown up yet.)")
        end
    else
        Print("Unroll your Cozy Sleeping Bag and stand in it: after " .. Delay() .. " still seconds the camera "
            .. "drifts.")
    end
end

SLASH_QUIETREST1 = "/qrest"
SLASH_QUIETREST2 = "/quietrest"
SlashCmdList.QUIETREST = function(msg)
    local word = strtrim(msg or ""):lower()
    local seconds = tonumber(word)
    if word == "" then
        Status()
    elseif word == "on" or word == "off" then
        SetOn(word == "on")
        Print(word == "on" and "On: the camera drifts in your sleeping bag." or "Off.")
    elseif word == "try" or word == "now" then
        Try()
    elseif seconds and seconds >= 1 and seconds <= 600 then
        SetDelay(math.floor(seconds + 0.5))
        Print("The camera drifts after " .. Delay() .. " still seconds in the bag.")
    else
        Print("/qrest: whether you're in your sleeping bag.  /qrest on / off.  /qrest 20: start after 20 seconds.  "
            .. "/qrest try: drift here now.")
    end
end

-- ---------- events ----------
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LEAVING_WORLD")
events:RegisterEvent("UNIT_AURA")
events:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
events:RegisterEvent("UNIT_SPELLCAST_START")
events:RegisterEvent("PLAYER_STARTED_MOVING")
events:RegisterEvent("PLAYER_STOPPED_MOVING")
events:RegisterEvent("PLAYER_STARTED_TURNING")
events:RegisterEvent("PLAYER_STARTED_LOOKING")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("CINEMATIC_START")
events:RegisterEvent("PLAY_MOVIE")
for event in pairs(CHAT) do pcall(events.RegisterEvent, events, event) end
events:SetScript("OnEvent", function(_, event, unit, sender, spellID)
    if CHAT[event] then
        ShowChat(event, unit, sender)
    elseif event == "UNIT_AURA" then
        if unit == "player" then
            NoteStacks()
            Check()
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if unit == "player" and not issecret(spellID) and spellID == UNROLL then
            local x, y, instance = Where()
            if x then bag = { x = x, y = y, instance = instance, ends = GetTime() + BAG_LIFE } end
            C_Timer.After(0.5, Check)
        end
    elseif event == "UNIT_SPELLCAST_START" then
        if unit == "player" then Stir() end
    elseif event == "PLAYER_LEAVING_WORLD" then
        trying = nil
        Stop(true)
        LookOut(true)
        watch:Hide()
    elseif event == "PLAYER_ENTERING_WORLD" then
        stacks = nil
        NoteStacks()
        Check()
    elseif event == "PLAYER_STOPPED_MOVING" or event == "PLAYER_REGEN_ENABLED" then
        Check()
    else
        -- moving, turning, the mouse taking the camera, a fight, a cinematic
        Stir()
    end
end)
