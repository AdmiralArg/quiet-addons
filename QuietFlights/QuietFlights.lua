-- Quiet Flights: every flight master of your side on the world map and the zone maps, green where this character
-- has the flight point and red where it hasn't yet, so a trip to pick up the missing ones can be planned.
--
-- Where it comes from (WoW Forever 1.60.1):
--  * where the flight masters are: Data.lua, made from the client's own TaxiNodes table (tools\flight-data). The
--    game also lists a map's flight points (C_TaxiMap.GetTaxiNodesForMap): where it does, its own place on that
--    map is used. Its list can't tell which ones a character has (on Forever it marks none undiscovered).
--  * which ones this character has: only the flight map knows. Each time it opens (TAXIMAP_OPENED) the flight
--    points it offers (C_TaxiMap.GetAllTaxiNodes: current and reachable; and the old slot list, by name) are kept
--    for this character. A flight point is never lost, so nothing is taken off again.
--  * to start with something: what Polestar and Forever Dungeon Journal already remember for this character (their
--    own saved data, read only). Without them a flight point shows red until a flight map has listed it once.
local _, ns = ...

local TITLE = "Quiet Flights"
local PIN = "QuietFlightsPinTemplate"
local UI = QuietKit.UI
local C = UI.C

local CONTINENTS = { [0] = "Eastern Kingdoms", [1] = "Kalimdor" }

local issecret = issecretvalue or function() return false end

-- nil for a value the game keeps secret
local function Plain(value)
    if issecret(value) then return nil end
    return value
end

local function Print(msg)
    QuietKit.Print(TITLE, msg)
end

-- ---------- saved ----------
-- QuietFlightsDB (account): { off = true (no pins), only = true (only the ones to get) }
-- QuietFlightsCharDB (this character): { known = { [nodeID] = true } }
local function DB()
    QuietFlightsDB = QuietFlightsDB or {}
    return QuietFlightsDB
end

local function Known()
    QuietFlightsCharDB = QuietFlightsCharDB or {}
    local db = QuietFlightsCharDB
    db.known = db.known or {}
    return db.known
end

local MODE_NAME = { all = "All", missing = "Only the ones to get", off = "None" }

-- "off", "missing" or "all". On and off is one switch, the filter another: turned on again, the map shows what it
-- showed before.
local function Mode()
    local db = DB()
    if db.off then return "off" end
    return db.only and "missing" or "all"
end

-- ---------- sides ----------
-- 1 Alliance, 2 Horde, 3 both (Data.lua's), or nil while the game doesn't say
local function MySide()
    local ok, faction = pcall(UnitFactionGroup, "player")
    faction = ok and Plain(faction)
    if faction == "Alliance" then return 1 end
    if faction == "Horde" then return 2 end
    return nil
end

local function Ours(side)
    local mine = MySide()
    return side == 3 or mine == nil or side == mine
end

-- The game's FlightPathFaction (Neutral 0, Horde 1, Alliance 2) as a side
local function SideOf(faction)
    local F = Enum and Enum.FlightPathFaction
    if faction == (F and F.Horde or 1) then return 2 end
    if faction == (F and F.Alliance or 2) then return 1 end
    return 3
end

-- ---------- what this character has ----------
local function Fold(name)
    return type(name) == "string" and strtrim(name):lower() or nil
end

-- Our side's nodes by name (lower case): a name can belong to two (Booty Bay, Gadgetzan), one a side
local byName
local function NodesNamed(name)
    if not byName then
        byName = {}
        for id, n in pairs(ns.Nodes) do
            local key = Fold(n[5])
            byName[key] = byName[key] or {}
            table.insert(byName[key], id)
        end
    end
    local out = {}
    for _, id in ipairs(byName[Fold(name)] or {}) do
        if Ours(ns.Nodes[id][2]) then out[#out + 1] = id end
    end
    return out
end

local function Has(id)
    return Known()[id] == true
end

-- true when this added something
local function Learn(id)
    local known = Known()
    if type(id) ~= "number" or known[id] then return false end
    known[id] = true
    return true
end

local function LearnName(name)
    local added = false
    for _, id in ipairs(NodesNamed(name)) do
        if Learn(id) then added = true end
    end
    return added
end

-- What the open flight map offers: true when something new was kept
local function ReadFlightMap()
    local added = false
    local S = Enum and Enum.FlightPathState
    local CURRENT, REACHABLE = S and S.Current or 0, S and S.Reachable or 1
    local mapID = GetTaxiMapID and Plain(GetTaxiMapID())
    if mapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes then
        local ok, list = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
        if ok and type(Plain(list)) == "table" then
            for _, info in ipairs(list) do
                if type(info) == "table" then
                    local id, state = Plain(info.nodeID), Plain(info.state)
                    if Plain(info.isUndiscovered) ~= true and (state == CURRENT or state == REACHABLE) then
                        if Learn(id) then added = true end
                    end
                end
            end
        end
    end
    -- (the old slot list: names only, and only the ones you can fly to or stand at)
    if NumTaxiNodes and TaxiNodeName and TaxiNodeGetType then
        local ok, count = pcall(NumTaxiNodes)
        for i = 1, (ok and tonumber(Plain(count))) or 0 do
            local okType, kind = pcall(TaxiNodeGetType, i)
            local okName, name = pcall(TaxiNodeName, i)
            kind, name = okType and Plain(kind), okName and Plain(name)
            if (kind == "CURRENT" or kind == "REACHABLE") and LearnName(name) then added = true end
        end
    end
    return added
end

-- What other addons on this machine already remember for this character (their saved data, read only)
local function Adopt()
    local added = false
    local polestar = rawget(_G, "PolestarCharDB")
    local taxi = type(polestar) == "table" and type(polestar.flags) == "table" and polestar.flags.taxi
    if type(taxi) == "table" then
        for id, on in pairs(taxi) do
            if on == true and ns.Nodes[id] and Learn(id) then added = true end
        end
    end
    local fdj = rawget(_G, "ForeverDungeonJournalCharacterDB")
    local names = type(fdj) == "table" and fdj.flightPointsVersion == 2 and fdj.flightPoints
    if type(names) == "table" then
        for name, on in pairs(names) do
            if on == true and LearnName(name) then added = true end
        end
    end
    return added
end

-- ---------- places on a map ----------
local function XY(position)
    if not Plain(position) then return nil end
    local ok, x, y = pcall(function()
        if type(position.GetXY) == "function" then return position:GetXY() end
        return position.x, position.y
    end)
    x, y = ok and Plain(x), ok and Plain(y)
    if type(x) ~= "number" or type(y) ~= "number" then return nil end
    if x < 0 or x > 1 or y < 0 or y > 1 then return nil end
    return x, y
end

-- Where Data.lua's flight masters fall on a map: { [id] = { x, y } } (kept: a map doesn't move)
local fromData = {}
local function DataPlaces(mapID)
    if fromData[mapID] then return fromData[mapID] end
    local out = {}
    if C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D then
        for id, n in pairs(ns.Nodes) do
            local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, n[1], CreateVector2D(n[3], n[4]), mapID)
            local x, y = XY(ok and pos)
            if x then out[id] = { x, y } end
        end
    end
    fromData[mapID] = out
    return out
end

-- The flight points to draw on a map: { { id, x, y, name, known } }, and how many of each
local function Places(mapID)
    local places, seen = {}, {}
    local known = Known()
    local function Add(id, x, y, name, side)
        if seen[id] then return end
        seen[id] = true
        if not Ours(side) then return end
        places[#places + 1] = { id = id, x = x, y = y, name = name, known = Has(id) }
    end
    -- (the game's own list first: its place on this map. Only flight points Data.lua knows, or this character
    -- has: the list also holds the game's own, like the druids' and Eastern Plaguelands' towers)
    if C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap then
        local ok, list = pcall(C_TaxiMap.GetTaxiNodesForMap, mapID)
        if ok and type(Plain(list)) == "table" then
            for _, node in ipairs(list) do
                local id = type(node) == "table" and Plain(node.nodeID)
                local n = id and ns.Nodes[id]
                if n or (id and known[id]) then
                    local x, y = XY(node.position)
                    local name = Plain(node.name)
                    if x then
                        -- (the game's side for it where it says one: the table has none for a few)
                        local faction = Plain(node.faction)
                        local side = type(faction) == "number" and SideOf(faction) or (n and n[2]) or 3
                        Add(id, x, y, type(name) == "string" and name ~= "" and name or (n and n[5]) or "?", side)
                    end
                end
            end
        end
    end
    for id, at in pairs(DataPlaces(mapID)) do
        local n = ns.Nodes[id]
        Add(id, at[1], at[2], n[5], n[2])
    end
    local have, missing = 0, 0
    for _, p in ipairs(places) do
        if p.known then have = have + 1 else missing = missing + 1 end
    end
    return places, have, missing
end

-- ---------- the pins ----------
-- A circle cut out of a plain texture
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local function Round(parent, layer, size, sub)
    local tex = parent:CreateTexture(nil, layer, nil, sub)
    tex:SetSize(size, size)
    if parent.CreateMaskTexture then
        pcall(function()
            local mask = parent:CreateMaskTexture()
            mask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            mask:SetAllPoints(tex)
            tex:AddMaskTexture(mask)
        end)
    end
    return tex
end

local ICON = "Interface\\GossipFrame\\TaxiGossipIcon"
local SIZE = 18

local function PinTooltip(dot)
    local p = dot.place
    if not p then return end
    GameTooltip:SetOwner(dot, "ANCHOR_RIGHT")
    GameTooltip:SetText(p.name, C.title[1], C.title[2], C.title[3])
    if p.known then
        GameTooltip:AddLine("Collected", C.good[1], C.good[2], C.good[3])
    else
        GameTooltip:AddLine("Not collected: talk to the flight master here", C.warn[1], C.warn[2], C.warn[3])
    end
    GameTooltip:Show()
end

local pinMixin = CreateFromMixins(MapCanvasPinMixin)

function pinMixin:OnLoad()
    self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI")
    self:SetScalingLimits(1, 1.0, 1.2)
end

function pinMixin:OnAcquired(place)
    self:OnLoad()
    self:SetPosition(place.x, place.y)
    local dot = self.dot
    dot.place = place
    local c = place.known and C.good or C.warn
    dot.ring:SetColorTexture(c[1], c[2], c[3], 1)
    dot.inside:SetColorTexture(0.05, 0.05, 0.06, place.known and 0.85 or 0.75)
    dot.icon:SetDesaturated(not place.known)
    dot.icon:SetAlpha(place.known and 1 or 0.55)
    dot:Show()
end

function pinMixin:OnReleased()
    self.dot.place = nil
end

-- (a hack HereBeDragons uses too: the map calls this on pins in a fight, which errors for an addon's)
pinMixin.SetPassThroughButtons = function() end

local function NewPin(canvas)
    local pin = CreateFrame("Frame", nil, canvas)
    pin:SetSize(1, 1)
    Mixin(pin, pinMixin)
    local dot = CreateFrame("Frame", nil, pin)
    dot:SetSize(SIZE, SIZE)
    dot:SetPoint("CENTER")
    dot:EnableMouse(true)
    local shadow = Round(dot, "BACKGROUND", SIZE + 2)
    shadow:SetPoint("CENTER", 0, -1)
    shadow:SetColorTexture(0, 0, 0, 0.6)
    dot.ring = Round(dot, "BORDER", SIZE)
    dot.ring:SetPoint("CENTER")
    dot.inside = Round(dot, "ARTWORK", SIZE - 4)
    dot.inside:SetPoint("CENTER")
    dot.icon = dot:CreateTexture(nil, "OVERLAY")
    dot.icon:SetSize(SIZE - 6, SIZE - 6)
    dot.icon:SetPoint("CENTER")
    dot.icon:SetTexture(ICON)
    dot:SetScript("OnEnter", PinTooltip)
    dot:SetScript("OnLeave", function() GameTooltip:Hide() end)
    pin.dot = dot
    return pin
end

-- ---------- on the world map ----------
local provider = CreateFromMixins(MapCanvasDataProviderMixin)
local counts = { have = 0, missing = 0 }

function provider:RemoveAllData()
    self:GetMap():RemoveAllPinsByTemplate(PIN)
end

function provider:RefreshAllData()
    self:RemoveAllData()
    local map = self:GetMap()
    local mapID = map:GetMapID()
    counts.have, counts.missing = 0, 0
    if mapID then
        local places, have, missing = Places(mapID)
        counts.have, counts.missing = have, missing
        local mode = Mode()
        if mode ~= "off" then
            for _, p in ipairs(places) do
                if mode == "all" or not p.known then map:AcquirePin(PIN, p) end
            end
        end
    end
end

function provider:OnMapChanged()
    self:RefreshAllData()
end

local function Redraw()
    if WorldMapFrame and WorldMapFrame:IsShown() and provider:GetMap() then provider:RefreshAllData() end
end

local function Changed()
    Redraw()
    QuietKit.Refresh("quietflights")
end

local function SetMode(mode)
    local db = DB()
    db.off = (mode == "off") or nil
    if mode ~= "off" then db.only = (mode == "missing") or nil end
    Changed()
end

local function SetOn(on)
    DB().off = (not on) or nil
    Changed()
end

local function SetOnly(only)
    DB().only = only or nil
    Changed()
end

-- ---------- the switches in the map's gear menu ----------
-- The gear beside "Quests: 26/40" at the top of the map's quest list opens a menu ("Show Quest Objectives"); the two
-- switches go under it. The game names each menu by a tag, and Menu.ModifyMenu(tag, fn) adds to it. That menu's
-- tag on Forever isn't known from here (its interface code isn't on this machine), so it's read from the gear
-- itself: its menu is built by a function the gear keeps (menuGenerator); run against a stand-in menu, it says its
-- tag. Retail's tag for that menu is tried too. If no gear is found, the map's tracking menu gets them instead.
local function AddSwitches(_, root)
    if not root or not root.CreateCheckbox then return end
    local refresh = MenuResponse and MenuResponse.Refresh
    root:CreateDivider()
    root:CreateCheckbox("Show Flight Points", function() return Mode() ~= "off" end, function()
        SetOn(Mode() == "off")
        return refresh
    end)
    root:CreateCheckbox("Only Flight Points to Get", function() return DB().only == true end, function()
        SetOnly(not DB().only)
        return refresh
    end)
end

local added = {}
local function AddTo(tag)
    if type(tag) ~= "string" or tag == "" or added[tag] or not (Menu and Menu.ModifyMenu) then return false end
    added[tag] = true
    Menu.ModifyMenu(tag, AddSwitches)
    return true
end

-- A stand-in menu: remembers the tag it's given, and takes any other call quietly
local function TagOf(generator, owner)
    local tag
    local stub
    stub = setmetatable({}, { __index = function(_, key)
        if key == "SetTag" then return function(_, t) tag = t end end
        return function() return stub end
    end })
    pcall(generator, owner, stub)
    return tag
end

-- The gear of the map's quest list: a dropdown (it keeps menuGenerator) inside the quest list's frame
local function FindGear()
    local named = {
        QuestScrollFrame and QuestScrollFrame.SettingsDropdown,
        QuestMapFrame and QuestMapFrame.QuestsFrame and QuestMapFrame.QuestsFrame.SettingsDropdown,
        QuestMapFrame and QuestMapFrame.SettingsDropdown,
    }
    for _, f in pairs(named) do
        if type(f) == "table" and type(f.menuGenerator) == "function" then return f end
    end
    local function Search(frame, depth)
        if depth > 5 or type(frame) ~= "table" or not frame.GetChildren then return nil end
        for _, child in ipairs({ frame:GetChildren() }) do
            if type(child.menuGenerator) == "function" then return child end
            local found = Search(child, depth + 1)
            if found then return found end
        end
    end
    return Search(QuestMapFrame, 0)
end

local gearTagged = false
local function HookGear()
    if gearTagged then return end
    local gear = FindGear()
    local tag = gear and TagOf(gear.menuGenerator, gear)
    if tag then
        gearTagged = true
        AddTo(tag)
    end
end

local function HookMenus()
    if not (Menu and Menu.ModifyMenu) then return end
    AddTo("MENU_QUEST_MAP_FRAME_SETTINGS")
    HookGear()
    -- (the gear's menu may be set up when the map first opens: look again then, and fall back to the tracking menu)
    if not gearTagged and WorldMapFrame then
        WorldMapFrame:HookScript("OnShow", function()
            HookGear()
            if not gearTagged then AddTo("MENU_WORLD_MAP_TRACKING") end
        end)
    end
end

local hooked = false
local function HookMap()
    if hooked or not WorldMapFrame or not WorldMapFrame.AddDataProvider then return end
    hooked = true
    local pool
    if CreateUnsecuredRegionPoolInstance then
        pool = CreateUnsecuredRegionPoolInstance(PIN)
    else
        pool = CreateFramePool("FRAME")
    end
    pool.parent = WorldMapFrame:GetCanvas()
    pool.createFunc = function() return NewPin(WorldMapFrame:GetCanvas()) end
    pool.resetFunc = function(_, pin)
        pin:Hide()
        pin:ClearAllPoints()
        pin:OnReleased()
        pin.pinTemplate = nil
        pin.owningMap = nil
    end
    -- (older names of the same)
    pool.creationFunc = pool.createFunc
    pool.resetterFunc = pool.resetFunc
    WorldMapFrame.pinPools[PIN] = pool
    WorldMapFrame:AddDataProvider(provider)
    HookMenus()
end

-- ---------- what's left to get ----------
-- Per continent, our side's flight points: how many collected, and the names still to get
local function Summary()
    local out = {}
    for id, n in pairs(ns.Nodes) do
        if Ours(n[2]) then
            local c = out[n[1]] or { have = 0, all = 0, missing = {} }
            out[n[1]] = c
            c.all = c.all + 1
            if Has(id) then c.have = c.have + 1 else c.missing[#c.missing + 1] = n[5] end
        end
    end
    for _, c in pairs(out) do table.sort(c.missing) end
    return out
end

local function List()
    local s = Summary()
    for _, cont in ipairs({ 0, 1 }) do
        local c = s[cont]
        if c then
            local name = CONTINENTS[cont]
            if #c.missing == 0 then
                Print(name .. ": all " .. c.all .. " collected.")
            else
                Print(name .. ": get " .. #c.missing .. " more (" .. c.have .. " of " .. c.all .. " collected): "
                    .. table.concat(c.missing, "; "))
            end
        end
    end
end

-- ---------- settings ----------
QuietKit.Register({
    key = "quietflights",
    saved = "QuietFlightsDB",
    title = TITLE,
    icon = ICON,
    about = "Every flight master of your side on the world map: green where this character has the flight point, "
        .. "red where it hasn't yet.",
    how = "Open the world map: the gear beside \"Quests\" at the top of its quest list has Show Flight Points and "
        .. "Only Flight Points to Get. A flight point turns green once a flight master's map has listed it.",
    command = "/qflights",
    db = DB,
    items = {
        {
            label = "Flight points on the map",
            tip = "Green: collected. Red: still to get. Show Flight Points in the map's gear menu does the same.",
            get = function() return Mode() ~= "off" end,
            set = SetOn,
        },
        {
            label = "Only the ones to get",
            tip = "Only the red ones on the map, for planning a trip. Only Flight Points to Get in the map's gear "
                .. "menu does the same.",
            get = function() return DB().only == true end,
            set = SetOnly,
        },
        {
            label = "The ones to get, in chat",
            tip = "Each continent's flight points this character hasn't got yet, by name. Same as /qflights list.",
            text = "List",
            run = List,
        },
    },
})

-- ---------- /qflights ----------
SLASH_QUIETFLIGHTS1 = "/qflights"
SLASH_QUIETFLIGHTS2 = "/quietflights"
SlashCmdList.QUIETFLIGHTS = function(msg)
    local word = strtrim(msg or ""):lower()
    if word == "" or word == "list" then
        List()
    elseif word == "on" then
        SetOn(true)
        Print("On the map: " .. MODE_NAME[Mode()]:lower() .. ".")
    elseif word == "missing" or word == "all" or word == "off" then
        SetMode(word)
        Print("On the map: " .. MODE_NAME[word]:lower() .. ".")
    else
        Print("/qflights (or list): the flight points this character still has to get.")
        Print("/qflights on / off: the flight points on the map.  /qflights missing: only the ones to get.  "
            .. "/qflights all: every one.")
    end
end

-- ---------- events ----------
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("TAXIMAP_OPENED")
events:SetScript("OnEvent", function(_, event, arg)
    if event == "PLAYER_LOGIN" then
        Adopt()
        HookMap()
    elseif event == "ADDON_LOADED" then
        if arg == "Blizzard_WorldMap" then HookMap() end
    elseif event == "TAXIMAP_OPENED" then
        -- (the list fills a moment after the map opens)
        local function Read()
            if ReadFlightMap() then Redraw() end
        end
        Read()
        C_Timer.After(0.3, Read)
    end
end)
