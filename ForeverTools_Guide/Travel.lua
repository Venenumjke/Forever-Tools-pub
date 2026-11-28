-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...
local api = { version = 2, minor = 13 }
addon.Travel = api

local continents = {1415, 1414}
local WALK_SPEED, ARRIVAL_RADIUS = 7, 38
local active, tracker
local cachedTransports
local ended = {}

-- Location, zone, map coordinates and estimated wait plus travel time.
-- Crossings are directional where the boat calls at a third port.
local ports = {
    stormwind = {"Штормград", 1453, .218, .569},
    auberdineWest = {"Аубердин (западный причал)", 1439, .305, .409},
    auberdineSouth = {"Аубердин (южный причал)", 1439, .323, .441},
    auberdineNorth = {"Аубердин (северный причал)", 1439, .333, .398},
    teldrassil = {"деревня Рут’теран", 1438, .548, .972},
    menethil = {"гавань Менетилов (южный причал)", 1437, .047, .638},
    menethilNorth = {"гавань Менетилов (северный причал)", 1437, .045, .567},
    southshore = {"Южнобережье", 1424, .507, .704},
    theramore = {"Терамор", 1445, .717, .567},
    bootyBay = {"Пиратская Бухта", 1434, .257, .731},
    ratchet = {"Кабестан", 1413, .638, .388},
    feathermoon = {"крепость Оперённой Луны", 1444, .310, .395},
    feralas = {"Забытый берег", 1444, .435, .426},
}
local boats = {
    {"stormwind", "auberdineWest", 220, "Alliance", true},
    {"auberdineSouth", "menethilNorth", 210, "Alliance"},
    {"menethilNorth", "southshore", 150, "Alliance"},
    {"southshore", "auberdineSouth", 210, "Alliance"},
    {"auberdineNorth", "teldrassil", 120, "Alliance", true},
    {"menethil", "theramore", 220, "Alliance", true},
    {"bootyBay", "ratchet", 210, nil, true},
    {"feathermoon", "feralas", 110, "Alliance", true},
}

local function safe(value)
    if not issecretvalue or not issecretvalue(value) then return value end
end

local function call(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, a, b, c = pcall(fn, ...)
    if ok then return safe(a), safe(b), safe(c) end
end

local function vector(position)
    if not position then return end
    local x, y = call(position.GetXY, position)
    if type(x) == "number" and type(y) == "number" then return x, y end
end

local function vectorAt(x, y)
    if CreateVector2D then return CreateVector2D(x, y) end
    return { x = x, y = y }
end

local function toWorld(map, x, y)
    if not C_Map or not map or type(x) ~= "number" or type(y) ~= "number" then return end
    local world, point = call(C_Map.GetWorldPosFromMapPos, map, vectorAt(x, y))
    local north, west = vector(point)
    if type(world) ~= "number" or not north then return end
    return { world = world, north = north, west = west, map = map, x = x, y = y }
end

local function player()
    if not C_Map or call(IsInInstance) then return end
    local map = call(C_Map.GetBestMapForUnit, "player")
    if not map then return end
    local point = call(C_Map.GetPlayerMapPosition, map, "player")
    local x, y = vector(point)
    if x and (x ~= 0 or y ~= 0) then return toWorld(map, x, y) end
end

local function distance(a, b)
    if not a or a.world ~= b.world then return end
    local dx, dy = b.north - a.north, b.west - a.west
    return math.sqrt(dx * dx + dy * dy)
end

local function walkTime(from, to)
    local yards = distance(from, to)
    if not yards then return end
    return yards * (from.map and from.map == to.map and 1 or 1.18) / WALK_SPEED
end

local function getFlights()
    local flights = {}
    local faction = call(UnitFactionGroup, "player")
    local playerFaction = faction == "Alliance" and 2 or faction == "Horde" and 1
    local function collect(map)
        for _, node in ipairs(call(C_TaxiMap.GetTaxiNodesForMap, map) or {}) do
            local id, nodeFaction = safe(node.nodeID), safe(node.faction)
            local record = addon.flightNodes[id]
            if record and safe(node.isUndiscovered) == false and
               (nodeFaction == 0 or nodeFaction == playerFaction) then
                flights[id] = { world = record[1], north = record[2], west = record[3], name = safe(node.name) or "распорядитель полётов" }
            end
        end
    end
    if C_TaxiMap and C_Map then
        for _, map in ipairs(continents) do
            collect(map)
            for _, zone in ipairs(call(C_Map.GetMapChildrenInfo, map, 3, true) or {}) do
                local id = safe(zone.mapID)
                if id then collect(id) end
            end
        end
    end
    return flights
end

local function transportGraph()
    if cachedTransports then return cachedTransports end
    local faction = call(UnitFactionGroup, "player")
    local nodes, links = {}, {}
    local function connect(from, to, seconds, mode)
        if not nodes[from] or not nodes[to] then return end
        local edges = links[from] or {}
        edges[to] = { seconds = seconds, mode = mode }
        links[from] = edges
    end
    for id, point in pairs(getFlights()) do nodes[id] = point end
    for _, link in ipairs(addon.flightLinks) do connect(link[1], link[2], link[3], "fly") end
    for id, port in pairs(ports) do
        local point = toWorld(port[2], port[3], port[4])
        if point then
            point.name = port[1]
            nodes[id] = point
        end
    end
    for _, boat in ipairs(boats) do
        if not boat[4] or boat[4] == faction then
            connect(boat[1], boat[2], boat[3], "boat")
            if boat[5] then connect(boat[2], boat[1], boat[3], "boat") end
        end
    end
    cachedTransports = { nodes = nodes, links = links }
    return cachedTransports
end

local function solve(start, goal, graph)
    if not start or not goal then return end
    local nodes, links = graph.nodes, graph.links
    local costs, previous, edgeMode, settled = { start = 0 }, {}, {}, {}
    local function visit(current, to, seconds, mode)
        if not settled[to] and seconds and (not costs[to] or costs[current] + seconds < costs[to]) then
            costs[to], previous[to], edgeMode[to] = costs[current] + seconds, current, mode
        end
    end
    while true do
        local pick, best
        for id, cost in pairs(costs) do
            if not settled[id] and (not best or cost < best) then pick, best = id, cost end
        end
        if not pick then return end
        if pick == "goal" then break end
        settled[pick] = true
        local from = pick == "start" and start or nodes[pick]
        visit(pick, "goal", walkTime(from, goal), "walk")
        for id, point in pairs(nodes) do
            local walk = walkTime(from, point)
            if walk and walk <= 2000 then visit(pick, id, walk, "walk") end
        end
        for id, edge in pairs(links[pick] or {}) do visit(pick, id, edge.seconds, edge.mode) end
    end
    local reverse, id = {}, "goal"
    while id ~= "start" do
        local from = previous[id]
        local leg = { mode = edgeMode[id], from = from == "start" and start or nodes[from],
            to = id == "goal" and goal or nodes[id] }
        local later = reverse[#reverse]
        if leg.mode == "fly" and later and later.mode == "fly" then
            later.from = leg.from
        else
            reverse[#reverse + 1] = leg
        end
        id = from
    end
    local result = {}
    for index = #reverse, 1, -1 do result[#result + 1] = reverse[index] end
    return result, costs.goal
end

function api.Estimate(fromMap, fromX, fromY, toMap, toX, toY)
    local start = fromMap == "player" and player() or toWorld(fromMap, fromX, fromY)
    local _, seconds = solve(start, toWorld(toMap, toX, toY), transportGraph())
    return seconds
end

local function mapPosition(point)
    if point.map then return point end
    local map, pos = call(C_Map.GetMapPosFromWorldPos, point.world, vectorAt(point.north, point.west))
    local x, y = vector(pos)
    if map and x then return { map = map, x = x, y = y } end
end

local function bearing(from, target)
    local heading = call(GetPlayerFacing)
    local atan2 = math.atan2
    if type(heading) ~= "number" or not atan2 then return "" end
    local angle = atan2(target.west - from.west, target.north - from.north) - heading
    local directions = {"Прямо", "Левее", "Влево", "Назад налево", "Назад", "Назад направо", "Вправо", "Правее"}
    return directions[math.floor(angle / (math.pi / 4) + .5) % 8 + 1] .. ": "
end

local function updateTracker()
    if not active or not tracker then return end
    local place = player()
    local legs = active.legs
    local leg = legs[active.index]
    if place and place.world ~= active.world then
        active.world = place.world
        if leg and leg.mode == "walk" and place.world ~= leg.to.world then
            legs = solve(place, active.destination, transportGraph()) or legs
            if legs ~= active.legs then
                active.legs, active.index = legs, 1
                leg = legs[1]
            end
        end
    end
    local yards = leg and distance(place, leg.to)
    while leg and yards and yards <= (leg.mode == "fly" and 110 or ARRIVAL_RADIUS) do
        active.index = active.index + 1
        leg = legs[active.index]
        yards = leg and distance(place, leg.to)
    end
    local hint
    if not leg then
        hint = "Вы у цели."
        ended[active.owner] = "arrived"
    elseif leg.mode == "fly" then
        hint = call(UnitOnTaxi, "player") and "Перелёт: " .. leg.to.name
            or "Выберите перелёт: " .. leg.to.name
    elseif leg.mode == "boat" then
        hint = "Корабль до: " .. leg.to.name
    elseif yards then
        hint = bearing(place, leg.to) .. (leg.to.name or active.title) .. ("  (%d ярд.)"):format(math.floor(yards + .5))
    else
        hint = "Ориентир: " .. (leg.to.name or active.title)
    end
    tracker.text:SetText(hint)
    active.pin = leg and (leg.mode == "walk" and leg.to or leg.from) or active.goal
end

local function makeTracker()
    local frame = CreateFrame("Frame", "ForeverToolsTravelFrame", UIParent, "BackdropTemplate")
    frame:SetSize(410, 62)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -114)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    frame:SetBackdropColor(.05, .07, .09, .95)
    frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.text:SetPoint("TOPLEFT", 14, -11)
    frame.text:SetWidth(382)
    frame.text:SetJustifyH("LEFT")

    local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    button:SetPoint("BOTTOMRIGHT", -10, 7)
    button:SetSize(86, 20)
    button:SetText("На карте")
    button:SetScript("OnClick", function()
        if not active then return end
        local point = active.pin and mapPosition(active.pin) or active.goal
        local ok, message = addon.ShowMapPoint(point)
        if not ok and message then print("Forever Tools: " .. message) end
    end)

    local elapsed = 0
    frame:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + delta
        if elapsed >= .45 then
            elapsed = 0
            updateTracker()
        end
    end)
    return frame
end

function api.NavigateRoute(owner, stops)
    local goal = stops[1]
    if not goal then return false end
    local destination = toWorld(goal.map, goal.x, goal.y)
    local legs = solve(player(), destination, transportGraph())
    if not legs then return false end
    tracker = tracker or makeTracker()
    ended[owner] = nil
    active = { owner = owner, title = goal.title or "Цель", goal = goal,
        destination = destination, legs = legs, index = 1 }
    updateTracker()
    tracker:Show()
    return true
end

function api.Navigate(owner, map, x, y, title)
    return api.NavigateRoute(owner, {{ map = map, x = x, y = y, title = title }})
end

function api.Cancel(owner)
    if not active or active.owner ~= owner then return false end
    active = nil
    tracker:Hide()
    return true
end

function api.JourneyState()
    if active then return { owner = active.owner, busy = true } end
    return {}
end

function api.Ended(owner)
    return ended[owner]
end

function api.RenameStop(owner, _, title)
    if not active or active.owner ~= owner then return false end
    active.title = title
    updateTracker()
    return true
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("TAXI_NODE_STATUS_CHANGED")
events:RegisterEvent("TAXIMAP_CLOSED")
events:SetScript("OnEvent", function()
    cachedTransports = nil
end)
