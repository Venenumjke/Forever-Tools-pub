-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...
local WIDTH, HEIGHT = 606, 414
local window, map, dungeon, selected, following
local marking, manual, displayedArea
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

local russianLower = {}
local upper = "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"
local lower = "абвгдеёжзийклмнопрстуфхцчшщъыьэюя"
for index = 1, #upper, 2 do
    russianLower[upper:sub(index, index + 1)] = lower:sub(index, index + 1)
end

local function roomKey(value)
    if type(value) ~= "string" then return "" end
    return value:lower():gsub("[\208\209][\128-\191]", russianLower)
        :gsub("ё", "е"):gsub("’", "'"):gsub("%s+", " "):match("^%s*(.-)%s*$")
end

local function namesAtPlayer(dungeonName, mapName)
    local names, keys = {}, {}
    local instanceKey, mapKey = roomKey(dungeonName), roomKey(mapName)
    for _, reader in ipairs({GetSubZoneText or false, GetMinimapZoneText or false, GetZoneText or false}) do
        local name = call(reader)
        local key = roomKey(name)
        if key ~= "" and key ~= instanceKey and key ~= mapKey and not keys[key] then
            names[#names + 1], keys[key] = name, true
        end
    end
    return names
end

local function nativePosition(floor)
    if not C_Map or not floor.uiMap then return end
    local position = call(C_Map.GetPlayerMapPosition, floor.uiMap, "player")
    if not position then return end
    local ok, x, y = pcall(position.GetXY, position)
    if not ok then return end
    x, y = safe(x), safe(y)
    if type(x) == "number" and type(y) == "number" and x >= 0 and x <= 1 and
       y >= 0 and y <= 1 and (x ~= 0 or y ~= 0) then
        return x * floor.width, y * floor.height
    end
end

local function roomOnFloor(floors, name, nativeFloor)
    local key = roomKey(name)
    local found, point
    for index, floor in ipairs(floors) do
        if not nativeFloor or index == nativeFloor then
            if not floor.roomKeys then
                floor.roomKeys = {}
                for alias, coord in pairs(floor.rooms) do
                    floor.roomKeys[roomKey(alias)] = coord
                end
            end
            local coord = floor.roomKeys[key]
            if coord then
                if found then return nil end
                found, point = index, coord
            end
        end
    end
    return found, point
end

local function findPlayer(art, instanceName, uiMap)
    local names = namesAtPlayer(instanceName, art.name)
    local nativeFloor
    for index, floor in ipairs(art.floors) do
        if floor.uiMap and floor.uiMap == uiMap then
            local x, y = nativePosition(floor)
            if x then return {floor = index, x = x, y = y, source = "client", name = names[1]} end
            nativeFloor = index
            break
        end
    end

    local match
    for _, name in ipairs(names) do
        local floor, point = roomOnFloor(art.floors, name, nativeFloor)
        if floor then
            local location = {floor = floor, x = point[1], y = point[2], source = "room", name = name}
            if location.x then return location end
            match = match or location
        end
    end
    return match or {floor = nativeFloor, name = names[1]}
end

local function areaText(location)
    if not dungeon then return "Предпросмотр карты" end
    if marking then return "Выберите этаж и щёлкните на своём месте на карте." end
    if location.floor and location.floor ~= selected then
        return "Ваш уровень: " .. (map.floors[location.floor].name or "другой план")
    elseif location.source == "manual" then
        return "Ваша ручная отметка. Нажмите «К себе», чтобы переставить её."
    elseif location.source == "client" then
        return "Позиция персонажа"
    elseif location.source == "room" then
        return (location.x and "Примерное место: " or "Ваше помещение: ") .. location.name ..
            (location.x and "" or ". Укажите точку через «К себе».")
    elseif location.floor then
        return "Уровень известен. Чтобы указать место, нажмите «К себе»."
    elseif location.name then
        return "Уровень не определён: " .. location.name .. ". Нажмите «К себе» для отметки."
    end
    return "Клиент сообщает только название данжа. Нажмите «К себе» для отметки."
end

local function floorView(floor)
    local scale = math.min(WIDTH / floor.width, HEIGHT / floor.height)
    return scale, (WIDTH - floor.width * scale) / 2, (HEIGHT - floor.height * scale) / 2
end

local function redraw(focusPlayer)
    local id, instanceName = instance()
    if dungeon and id ~= dungeon then
        manual = nil
        window:Hide()
        return
    end
    local uiMap = C_Map and call(C_Map.GetBestMapForUnit, "player")
    local location = dungeon and findPlayer(map, instanceName, uiMap) or {}
    if manual and (location.x or location.name ~= manual.name or
       (location.floor and location.floor ~= manual.floor)) then
        manual = nil
    end
    displayedArea = location
    location = manual or location
    if focusPlayer then
        following = true
        marking = not displayedArea.x and (not manual or selected == manual.floor)
        if displayedArea.floor and not manual then selected = displayedArea.floor end
    end
    if displayedArea.x then marking = false end
    if following and location.floor and not marking then selected = location.floor end
    local floor = map.floors[selected]
    local scale, offsetX, offsetY = floorView(floor)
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

    window.floor:SetText(("%s  (%d / %d)"):format(floor.name or "Карта", selected, #map.floors))
    window.previous:SetEnabled(selected > 1)
    window.next:SetEnabled(selected < #map.floors)
    window.follow:SetEnabled(dungeon ~= nil)
    window.marker:Hide()
    if location.floor == selected and location.x and location.y then
        window.marker:ClearAllPoints()
        window.marker:SetPoint("CENTER", window.canvas, "TOPLEFT",
            offsetX + (location.x - floor.left) * scale, -(offsetY + (location.y - floor.top) * scale))
        local tint = location.source == "client" and { .25, .92, 1 } or { 1, .80, .27 }
        window.marker.dot:SetColorTexture(tint[1], tint[2], tint[3], 1)
        window.marker.text:SetText(location.source == "manual" and "Моя отметка" or "Вы")
        window.marker:Show()
    end
    window.status:SetText(areaText(location))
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
    frame.status:SetWidth(WIDTH)
    frame.status:SetJustifyH("LEFT")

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
        redraw(true)
    end)

    local canvas = CreateFrame("Frame", nil, frame)
    canvas:SetPoint("TOPLEFT", 20, -76)
    canvas:SetSize(WIDTH, HEIGHT)
    canvas:SetClipsChildren(true)
    local shade = canvas:CreateTexture(nil, "BACKGROUND")
    shade:SetAllPoints()
    shade:SetColorTexture(.035, .05, .052, 1)
    frame.canvas, frame.tiles = canvas, {}
    canvas:EnableMouse(true)
    canvas:SetScript("OnMouseUp", function(_, mouseButton)
        if not dungeon or not marking or mouseButton ~= "LeftButton" then return end
        if displayedArea.floor and selected ~= displayedArea.floor then
            selected = displayedArea.floor
            redraw()
            return
        end
        local floor = map.floors[selected]
        local scale, offsetX, offsetY = floorView(floor)
        local cursorX, cursorY = GetCursorPosition()
        local factor = canvas:GetEffectiveScale()
        local x = (cursorX / factor - canvas:GetLeft() - offsetX) / scale
        local y = (canvas:GetTop() - cursorY / factor - offsetY) / scale
        if x < 0 or y < 0 or x > floor.width or y > floor.height then return end
        manual = {floor = selected, x = floor.left + x, y = floor.top + y,
            source = "manual", name = displayedArea.name}
        following, marking = true, false
        redraw()
    end)
    frame.marker = CreateFrame("Frame", nil, canvas)
    frame.marker:SetSize(16, 16)
    frame.marker:SetFrameLevel(canvas:GetFrameLevel() + 3)
    local border = frame.marker:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints()
    border:SetColorTexture(.05, .05, .05, .95)
    frame.marker.dot = frame.marker:CreateTexture(nil, "ARTWORK")
    frame.marker.dot:SetPoint("TOPLEFT", 3, -3)
    frame.marker.dot:SetPoint("BOTTOMRIGHT", -3, 3)
    frame.marker.text = frame.marker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.marker.text:SetPoint("BOTTOM", frame.marker, "TOP", 0, 3)

    for _, event in ipairs({"ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD"}) do
        frame:RegisterEvent(event)
    end
    frame:SetScript("OnEvent", function(self, event)
        if event == "PLAYER_ENTERING_WORLD" then manual = nil end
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
    if dungeon ~= id then manual = nil end
    map, dungeon = art, id
    selected = saved and (not id or saved[1] == id) and saved[2] or 1
    following, marking = true, false
    window.title:SetText(art.name or name or "Карта подземелья")
    redraw()
    window:Show()
    return true
end

function addon.PrintDungeonLocation()
    local id, name = instance()
    local uiMap = C_Map and call(C_Map.GetBestMapForUnit, "player")
    local art = id and (addon.dungeonArt[id] or clientDungeon(uiMap))
    local location = art and findPlayer(art, name, uiMap) or {}
    print(("Forever Tools: данж=%s (%s), подзона=%s, миникарта=%s, источник=%s, этаж=%s"):format(
        name or "нет", tostring(id or "нет"), call(GetSubZoneText) or "нет",
        call(GetMinimapZoneText) or "нет", location.source or "нет", tostring(location.floor or "нет")))
end
