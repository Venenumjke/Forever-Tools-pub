-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...
local WIDTH, HEIGHT = 606, 414
local window, map, dungeon, selected, following
local routeMaps = {
    SunkenTemple = {109}, BlackrockDepths = {230}, BlackmawHold = {2974},
    LowerBlackrockSpire = {229, 1}, UpperBlackrockSpire = {229, 2}, ShapersTerrace = {3001},
    DireMaulWest = {429, 1}, DireMaulNorth = {429, 2}, DireMaulEast = {429, 3},
    Scholomance = {289}, StratholmeLive = {329}, StratholmeUndead = {329}, alcaz = {2994},
}

local function safe(value)
    if not issecretvalue or not issecretvalue(value) then return value end
end

local function call(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, result = pcall(fn, ...)
    if ok then return safe(result) end
end

local function uiArt(id, name)
    if not C_Map or not id then return end
    for index, layer in ipairs(call(C_Map.GetMapArtLayers, id) or {}) do
        local list = call(C_Map.GetMapArtLayerTextures, id, index)
        local tw, th = safe(layer.tileWidth), safe(layer.tileHeight)
        local width, height = safe(layer.layerWidth), safe(layer.layerHeight)
        if list and #list > 0 and #list <= 64 and tw and th and width and height and tw > 0 and th > 0 then
            local columns = math.ceil(width / tw)
            local tiles = {}
            for n, file in ipairs(list) do
                file = safe(file)
                if file and file ~= 0 then
                    local x, y = ((n - 1) % columns) * tw, math.floor((n - 1) / columns) * th
                    local w, h = math.min(tw, width - x), math.min(th, height - y)
                    if w > 0 and h > 0 then
                        tiles[#tiles + 1] = {file, x, y, w, h, 0, 0, 0, h / th, w / tw, 0, w / tw, h / th}
                    end
                end
            end
            if #tiles > 0 then
                return { name = name, uiMap = id, left = 0, top = 0, width = width,
                    height = height, tiles = tiles, rooms = {} }
            end
        end
    end
end

local function clientDungeon(id)
    if not C_Map or not id then return end
    local info = call(C_Map.GetMapInfo, id)
    local kind = info and safe(info.mapType)
    if kind ~= 4 and kind ~= 5 then return end
    local group = call(C_Map.GetMapGroupID, id)
    local members = group and call(C_Map.GetMapGroupMembersInfo, group)
    local floors = {}
    for _, member in ipairs(members or {}) do
        local floor = uiArt(safe(member.mapID), safe(member.name))
        if floor then
            floor.order = safe(member.relativeHeightIndex) or #floors
            floors[#floors + 1] = floor
        end
    end
    table.sort(floors, function(a, b) return a.order < b.order end)
    if #floors == 0 then floors[1] = uiArt(id, safe(info.name)) end
    if #floors > 0 then return { name = safe(info.name), floors = floors } end
end

local function instance()
    if not GetInstanceInfo then return end
    local name, kind, _, _, _, _, _, id = GetInstanceInfo()
    kind = safe(kind)
    if kind == "party" or kind == "raid" then return safe(id), safe(name) end
end

local function roomName(dungeonName)
    local sub, minimap = call(GetSubZoneText), call(GetMinimapZoneText)
    if type(sub) == "string" and sub ~= "" and sub ~= dungeonName then return sub end
    if type(minimap) == "string" and minimap ~= "" and minimap ~= dungeonName then return minimap end
end

local function playerOnFloor(room, uiMap)
    local found, pin
    for n, floor in ipairs(map.floors) do
        if floor.uiMap and floor.uiMap == uiMap then
            local position = call(C_Map.GetPlayerMapPosition, uiMap, "player")
            if position and position.GetXY then
                local ok, x, y = pcall(position.GetXY, position)
                if ok then x, y = safe(x), safe(y) end
                if ok and type(x) == "number" and type(y) == "number" and x >= 0 and x <= 1 and
                   y >= 0 and y <= 1 and (x ~= 0 or y ~= 0) then
                    return n, x * floor.width, y * floor.height, false
                end
            end
            return n
        end
        local roomPoint = floor.rooms[room]
        if roomPoint then
            if found then return end -- same name on multiple floors
            found, pin = n, roomPoint
        end
    end
    if found then return found, pin[1], pin[2], true end
end

local function areaText(room, currentFloor, approximate, hasPin)
    if currentFloor and currentFloor ~= selected then
        return "Вы в другом разделе · " .. map.floors[currentFloor].name
    elseif hasPin and not approximate then
        return "Позиция персонажа"
    elseif room and currentFloor then
        return (hasPin and "Примерное помещение · " or "Ваше помещение · ") .. room
    elseif currentFloor then
        return "Текущий уровень · место внутри уровня неизвестно"
    elseif room then
        return "Помещение · " .. room .. " · уровень неизвестен"
    end
    return "Уровень не определён. Выберите нужный план."
end

local function redraw()
    local id, instanceName = instance()
    if dungeon and id ~= dungeon then
        window:Hide()
        return
    end
    local uiMap = C_Map and call(C_Map.GetBestMapForUnit, "player")
    local room, playerFloor, x, y, approximate
    if dungeon then
        room = roomName(instanceName)
        playerFloor, x, y, approximate = playerOnFloor(room, uiMap)
    end
    if following and playerFloor then selected = playerFloor end
    local floor = map.floors[selected]
    local scale = math.min(WIDTH / floor.width, HEIGHT / floor.height)
    local offsetX, offsetY = (WIDTH - floor.width * scale) / 2, (HEIGHT - floor.height * scale) / 2
    if window.rendered ~= floor then
        window.rendered = floor
        for n, tile in ipairs(floor.tiles) do
            local texture = window.tiles[n] or window.canvas:CreateTexture(nil, "ARTWORK")
            window.tiles[n] = texture
            texture:ClearAllPoints()
            texture:SetTexture(tile[1], "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            texture:SetPoint("TOPLEFT", window.canvas, "TOPLEFT",
                offsetX + (tile[2] - floor.left) * scale, -(offsetY + (tile[3] - floor.top) * scale))
            texture:SetSize(tile[4] * scale, tile[5] * scale)
            if tile[6] then
                texture:SetTexCoord(tile[6], tile[7], tile[8], tile[9], tile[10], tile[11], tile[12], tile[13])
            elseif floor.terrain then
                texture:SetTexCoord(0, 1, 0, 1)
            else
                texture:SetTexCoord(0, 1, 1, 1, 0, 0, 1, 0)
            end
            texture:Show()
        end
        for n = #floor.tiles + 1, #window.tiles do window.tiles[n]:Hide() end
    end

    window.floor:SetText(("%s  ·  %d / %d"):format(floor.name or "Карта", selected, #map.floors))
    window.previous:SetEnabled(selected > 1)
    window.next:SetEnabled(selected < #map.floors)
    window.follow:SetEnabled(dungeon ~= nil and not following)
    window.marker:Hide()
    local pin = playerFloor == selected and x and y
    if pin then
        window.marker:ClearAllPoints()
        window.marker:SetPoint("CENTER", window.canvas, "TOPLEFT",
            offsetX + (x - floor.left) * scale, -(offsetY + (y - floor.top) * scale))
        local diameter = approximate and 32 or 17
        window.marker:SetSize(diameter, diameter)
        window.marker:Show()
    end
    window.status:SetText(dungeon and areaText(room, playerFloor, approximate, pin) or "")
end

local function makeWindow()
    local frame = CreateFrame("Frame", "ForeverToolsDungeonMap", UIParent, "BackdropTemplate")
    frame:SetSize(646, 522)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 16,
        insets = { left = 5, right = 5, top = 5, bottom = 5 },
    })
    frame:SetBackdropColor(.07, .09, .10, .98)
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -8, -8)
    if UISpecialFrames then table.insert(UISpecialFrames, frame:GetName()) end

    local function label(font, anchor, x, y)
        local text = frame:CreateFontString(nil, "OVERLAY", font)
        text:SetPoint(anchor, x, y)
        return text
    end
    frame.title = label("GameFontNormalLarge", "TOPLEFT", 20, -17)
    frame.floor = label("GameFontHighlight", "TOPLEFT", 20, -49)
    frame.status = label("GameFontHighlightSmall", "BOTTOMLEFT", 20, 17)

    local function button(text, x, width, action)
        local control = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        control:SetSize(width, 23)
        control:SetPoint("TOPRIGHT", x, -43)
        control:SetText(text)
        control:SetScript("OnClick", action)
        return control
    end
    frame.previous = button("<", -164, 30, function()
        selected, following = selected - 1, false
        redraw()
    end)
    frame.next = button(">", -130, 30, function()
        selected, following = selected + 1, false
        redraw()
    end)
    frame.follow = button("К себе", -20, 104, function()
        following = true
        redraw()
    end)

    local canvas = CreateFrame("Frame", nil, frame)
    canvas:SetPoint("TOPLEFT", 20, -76)
    canvas:SetSize(WIDTH, HEIGHT)
    canvas:SetClipsChildren(true)
    local shade = canvas:CreateTexture(nil, "BACKGROUND")
    shade:SetAllPoints()
    shade:SetColorTexture(.035, .05, .052, 1)
    frame.canvas, frame.tiles = canvas, {}
    frame.marker = canvas:CreateTexture(nil, "OVERLAY")
    frame.marker:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    for _, event in ipairs({"ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD"}) do
        frame:RegisterEvent(event)
    end
    frame:SetScript("OnEvent", function(self)
        if self:IsShown() then redraw() end
    end)
    local elapsed = 0
    frame:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + delta
        if elapsed >= .5 then
            elapsed = 0
            redraw()
        end
    end)
    frame:Hide()
    return frame
end

function addon.HideDungeonMap()
    if window then window:Hide() end
end

function addon.ToggleDungeonMap(routeKey)
    if window and window:IsShown() then
        addon.HideDungeonMap()
        return false
    end
    local id, name = instance()
    local uiMap = C_Map and call(C_Map.GetBestMapForUnit, "player")
    local saved = routeMaps[routeKey]
    local art = id and (addon.dungeonArt[id] or clientDungeon(uiMap)) or
        (not id and saved and addon.dungeonArt[saved[1]])
    if not art or not art.floors[1] then return false, "Для этого подземелья ещё нет плана." end
    window = window or makeWindow()
    map, dungeon = art, id
    selected = saved and (not id or saved[1] == id) and saved[2] or 1
    following = true
    window.title:SetText(art.name or name or "Карта подземелья")
    redraw()
    window:Show()
    return true
end
