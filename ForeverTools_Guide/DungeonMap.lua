-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...
local WIDTH, HEIGHT = 600, 400
local window, saved, instance, floors, selected, rendered, location
local boss, manualPin, armed
local follow, elapsed = true, 0

local function readable(value)
    return not issecretvalue or not issecretvalue(value)
end

local function number(value)
    return readable(value) and type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function fraction(value)
    return number(value) and value >= 0 and value <= 1
end

local function key(text)
    if not readable(text) or type(text) ~= "string" then return "" end
    return text:lower():gsub("’", "'"):gsub("^%s+", ""):gsub("%s+$", "")
end

local function matches(aliases, value)
    if value == "" then return false end
    for _, alias in ipairs(aliases or {}) do
        if key(alias) == value then return true end
    end
    return false
end

local function mapCall(method, ...)
    local fn = C_Map and C_Map[method]
    if type(fn) ~= "function" then return end
    local ok, value = pcall(fn, ...)
    if ok and readable(value) then return value end
end

local function playerPoint(map)
    local value = mapCall("GetPlayerMapPosition", map, "player")
    if not value or not value.GetXY then return end
    local ok, x, y = pcall(value.GetXY, value)
    if ok and fraction(x) and fraction(y) and (x ~= 0 or y ~= 0) then return x, y end
end

local function nativeFloor(id, name)
    local layers = mapCall("GetMapArtLayers", id)
    for index, layer in ipairs(layers or {}) do
        local tiles = mapCall("GetMapArtLayerTextures", id, index)
        local tw, th = layer.tileWidth, layer.tileHeight
        local w, h = layer.layerWidth, layer.layerHeight
        if tiles and #tiles > 0 and #tiles <= 48 and tw and th and w and h and
           tw > 0 and th > 0 and w > 0 and h > 0 then
            return { id = "native:" .. id, map = id, name = name,
                tiles = tiles, width = w, height = h, tileWidth = tw, tileHeight = th }
        end
    end
end

local function getFloors(id, map)
    local authored = addon.dungeonLayouts[id]
    if authored then return authored end
    local native = {}
    local info = map and mapCall("GetMapInfo", map)
    if info and (info.mapType == 4 or info.mapType == 5) then
        local group = mapCall("GetMapGroupID", map)
        local members = group and mapCall("GetMapGroupMembersInfo", group)
        for _, member in ipairs(members or {}) do
            local floor = nativeFloor(member.mapID, member.name)
            if floor then
                floor.order = member.relativeHeightIndex or #native
                native[#native + 1] = floor
            end
        end
        table.sort(native, function(a, b) return a.order < b.order end)
        if #native > 1 then return native end
        if #native == 0 then native[1] = nativeFloor(map, info.name) end
    end

    -- OpenMap 0.8.14 keeps separated floor art in its own installed package.
    -- Read references at runtime. No changes to its windows, options or files.
    local source, sourceField
    for _, field in ipairs({"MapDungeonMinimap", "MapDungeonDrawn", "MapDungeonMaps"}) do
        local catalog = OpenMap and OpenMap[field]
        local candidate = catalog and catalog[id]
        if type(candidate) == "table" and (not source or #candidate > #source) then
            source, sourceField = candidate, field
        end
    end
    if not source or (#source <= 1 and #native > 0) then return native end
    local result = {}
    local atlas = OpenMap.MapDungeonBosses
    local bossPins = atlas and atlas[sourceField == "MapDungeonMinimap" and ("minimap:" .. id) or id]
    if sourceField == "MapDungeonDrawn" and OpenMap.MapDungeonMaps and OpenMap.MapDungeonMaps[id] then bossPins = nil end
    for index, floor in ipairs(source) do
        if type(floor.tiles) == "table" and #floor.tiles == 12 then
            result[#result + 1] = { id = "openmap:" .. index .. ":" .. (floor.name or ""),
                name = floor.name or floor.wing, tiles = floor.tiles, credit = floor.credit, yards = floor.yards,
                bosses = bossPins, sourceIndex = index,
                width = 1002, height = 668, tileWidth = 256, tileHeight = 256 }
        end
    end
    return #result > 0 and result or native
end

local function roomName(dungeon)
    for _, reader in ipairs({GetMinimapZoneText or false, GetSubZoneText or false}) do
        local name = reader and reader()
        local tag = key(name)
        if tag ~= "" and tag ~= key(dungeon) then return name, tag end
    end
    return nil, ""
end

local function locate(map, room, tag)
    local marked = saved and saved.dungeonRooms and saved.dungeonRooms[instance]
    local hint = marked and marked[tag]
    local exactFloor
    local encounter = boss or (UnitName and UnitName("boss1"))
    for index, floor in ipairs(floors) do
        if floor.map and floor.map == map then
            local x, y = playerPoint(map)
            if x then return { floor = index, x = x, y = y, text = "Позиция персонажа" } end
            exactFloor = index
        end
    end
    for index, floor in ipairs(floors) do
        if hint and hint.floor == floor.id and fraction(hint.x) and fraction(hint.y) then
            return { floor = index, x = hint.x, y = hint.y, approx = true, text = "Ваш ориентир · " .. room }
        end
        for _, node in ipairs(floor.rooms or {}) do
            local here = matches(node[4], tag)
            if here or matches(node[5], key(encounter)) then
                return { floor = index, x = node[2], y = node[3], approx = true,
                    text = "Примерно · " .. (here and room or encounter) }
            end
        end
        if floor.name and tag ~= "" and tag == key(floor.name) then exactFloor = index end
    end
    local bossKey = key(encounter)
    if bossKey ~= "" then
        for index, floor in ipairs(floors) do
            for bossName, point in pairs(floor.bosses or {}) do
                if point[1] == floor.sourceIndex and key(bossName) == bossKey and fraction(point[2]) and fraction(point[3]) then
                    return { floor = index, x = point[2], y = point[3], approx = true, text = "Примерно · " .. encounter }
                end
            end
        end
    end
    if manualPin and manualPin.tag == tag then return manualPin end
    if exactFloor then
        local floor = floors[exactFloor]
        if floor.yards and UnitPosition then
            local north, east, _, id = UnitPosition("player")
            if number(north) and number(east) and number(id) and id == instance then
                local originX, originY, span = unpack(floor.yards)
                local x = (17066.67 - east - originX) / span
                local y = (17066.67 - north - originY) / (span * floor.height / floor.width)
                if fraction(x) and fraction(y) then return { floor = exactFloor, x = x, y = y, text = "Позиция персонажа" } end
            end
        end
        return { floor = exactFloor, text = "Текущий этаж · место внутри этажа неизвестно" }
    end
    return { text = room and ("Помещение · " .. room .. " · этаж неизвестен") or "Этаж неизвестен · выберите его вручную" }
end

local function label(parent, font, point, x, y)
    local text = parent:CreateFontString(nil, "OVERLAY", font)
    text:SetPoint(point, parent, point, x, y)
    return text
end

local function button(parent, text, width, point, x, y, click)
    local control = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    control:SetPoint(point, parent, point, x, y)
    control:SetSize(width, 24)
    control:SetText(text)
    control:SetScript("OnClick", click)
    return control
end

local function color(frame, layer, r, g, b, a)
    local texture = frame:CreateTexture(nil, layer)
    texture:SetColorTexture(r, g, b, a or 1)
    return texture
end

local function roomBox(canvas)
    local box = CreateFrame("Frame", nil, canvas)
    box:SetSize(142, 36)
    local fill = color(box, "BACKGROUND", .12, .23, .25)
    fill:SetAllPoints()
    box.title = label(box, "GameFontHighlightSmall", "CENTER", 0, 0)
    box.title:SetWidth(134)
    return box
end

local function drawFloor(floor)
    local canvas = window.canvas
    for _, pool in ipairs({window.tiles, window.rooms, window.edges}) do
        for _, object in ipairs(pool) do object:Hide() end
    end
    if not floor then return end
    if floor.rooms then
        for index, room in ipairs(floor.rooms) do
            local box = window.rooms[index] or roomBox(canvas)
            window.rooms[index] = box
            box:ClearAllPoints()
            box:SetPoint("CENTER", canvas, "TOPLEFT", room[2] * WIDTH, -room[3] * HEIGHT)
            box.title:SetText(room[1])
            box:Show()
        end
        for index, link in ipairs(floor.links) do
            local first, last = floor.rooms[link[1]], floor.rooms[link[2]]
            local dx, dy = (last[2] - first[2]) * WIDTH, (first[3] - last[3]) * HEIGHT
            local line = window.edges[index] or color(canvas, "BORDER", .43, .66, .64)
            window.edges[index] = line
            line:ClearAllPoints()
            line:SetPoint("CENTER", canvas, "TOPLEFT", (first[2] + last[2]) * WIDTH / 2, -(first[3] + last[3]) * HEIGHT / 2)
            line:SetSize(math.sqrt(dx * dx + dy * dy), 2)
            line:SetRotation(math.atan2 and math.atan2(dy, dx) or math.atan(dy, dx))
            line:Show()
        end
    else
        local columns = math.ceil(floor.width / floor.tileWidth)
        local scale = math.min(WIDTH / floor.width, HEIGHT / floor.height)
        local left, top = (WIDTH - floor.width * scale) / 2, (HEIGHT - floor.height * scale) / 2
        for index, file in ipairs(floor.tiles) do
            local col, row = (index - 1) % columns, math.floor((index - 1) / columns)
            local x, y = col * floor.tileWidth, row * floor.tileHeight
            local w, h = math.min(floor.tileWidth, floor.width - x), math.min(floor.tileHeight, floor.height - y)
            if w > 0 and h > 0 then
                local tile = window.tiles[index] or canvas:CreateTexture(nil, "ARTWORK")
                window.tiles[index] = tile
                tile:ClearAllPoints()
                tile:SetPoint("TOPLEFT", canvas, "TOPLEFT", left + x * scale, -top - y * scale)
                tile:SetSize(w * scale, h * scale)
                tile:SetTexCoord(0, w / floor.tileWidth, 0, h / floor.tileHeight)
                tile:SetTexture(file)
                tile:Show()
            end
        end
    end
end

local function update()
    local name, kind, _, _, _, _, _, id = GetInstanceInfo()
    local inDungeon = number(id) and id > 0 and readable(kind) and (kind == "party" or kind == "raid")
    if not readable(name) then name = nil end
    if not inDungeon then id = nil end
    local map = id and mapCall("GetBestMapForUnit", "player")
    if id ~= instance or map ~= window.map or not floors then
        if id ~= instance then
            selected, manualPin, boss, armed, follow = 1, nil, nil, false, true
        end
        instance, window.map = id, map
        floors = id and getFloors(id, map) or {}
        selected = math.min(selected or 1, math.max(1, #floors))
    end
    local room, tag = roomName(name)
    location = id and locate(map, room, tag) or nil
    if follow and location and location.floor then selected = location.floor end
    local floor = floors[selected]
    if floor ~= rendered then
        drawFloor(floor)
        rendered = floor
    end
    window.title:SetText(id and name or "Карта подземелья")
    window.floor:SetText(floor and ("%s   %d / %d"):format(floor.name or "Этаж", selected, #floors) or "")
    window.previous:SetEnabled(selected > 1)
    window.next:SetEnabled(selected < #floors)
    window.follow:SetEnabled(#floors > 0)
    window.follow:SetText(follow and "Авто ✓" or "К себе")
    window.mark:SetEnabled(floor ~= nil)
    window.mark:SetText(armed and "Укажи на карте" or "Я здесь")
    window.hint:SetText(floor and (floor.hint and ("Схема · " .. floor.hint) or
        (floor.credit and ("Карта · " .. floor.credit)) or "") or "")
    if not id then
        window.status:SetText("Зайди в подземелье, чтобы открыть его этажи.")
    elseif not floor then
        window.status:SetText(room and ("Помещение · " .. room .. " · карта пока недоступна") or "Для этого подземелья пока нет карты.")
    elseif armed then
        window.status:SetText("Щёлкни на своём месте на выбранном этаже.")
    elseif location.floor and location.floor ~= selected then
        window.status:SetText("Персонаж на другом этаже · " .. (floors[location.floor].name or location.floor))
    else
        window.status:SetText(location.text)
    end
    window.dot:Hide()
    if floor and location.floor == selected and location.x then
        local x, y = location.x * WIDTH, location.y * HEIGHT
        if not floor.rooms then
            local scale = math.min(WIDTH / floor.width, HEIGHT / floor.height)
            x = (WIDTH - floor.width * scale) / 2 + location.x * floor.width * scale
            y = (HEIGHT - floor.height * scale) / 2 + location.y * floor.height * scale
        end
        window.dot:ClearAllPoints()
        window.dot:SetPoint("CENTER", window.canvas, "TOPLEFT", x, -y)
        window.dot:SetSize(location.approx and 17 or 12, location.approx and 17 or 12)
        window.dot:SetVertexColor(location.approx and .98 or .25, location.approx and .74 or .9, location.approx and .30 or 1)
        window.dot:Show()
    end
end

local function markHere(canvas)
    local floor = floors[selected]
    if not armed or not floor then return end
    local scale = canvas:GetEffectiveScale()
    local sx, sy = GetCursorPosition()
    local x, y = sx / scale - canvas:GetLeft(), canvas:GetTop() - sy / scale
    local w, h = WIDTH, HEIGHT
    if not floor.rooms then
        local fit = math.min(WIDTH / floor.width, HEIGHT / floor.height)
        w, h = floor.width * fit, floor.height * fit
        x, y = x - (WIDTH - w) / 2, y - (HEIGHT - h) / 2
    end
    x, y = x / w, y / h
    if not fraction(x) or not fraction(y) then return end
    local _, tag = roomName(GetInstanceInfo())
    if tag ~= "" and saved then
        saved.dungeonRooms = saved.dungeonRooms or {}
        local list = saved.dungeonRooms[instance] or {}
        saved.dungeonRooms[instance] = list
        list[tag] = { floor = floor.id, x = x, y = y }
    else
        manualPin = { floor = selected, x = x, y = y, tag = tag, approx = true, text = "Ваша отметка" }
    end
    armed, follow = false, true
    update()
end

local function makeWindow()
    local frame = CreateFrame("Frame", "ForeverToolsDungeonMapFrame", UIParent, "BackdropTemplate")
    frame:SetSize(WIDTH + 32, HEIGHT + 122)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    frame:SetBackdropColor(.035, .066, .074, .98)
    frame:SetBackdropBorderColor(.33, .50, .50, 1)
    if UISpecialFrames then tinsert(UISpecialFrames, "ForeverToolsDungeonMapFrame") end
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -4, -3)
    close:SetScript("OnClick", function() frame:Hide() end)
    frame.title = label(frame, "GameFontNormalLarge", "TOPLEFT", 16, -12)
    frame.floor = label(frame, "GameFontHighlight", "TOPLEFT", 16, -42)
    frame.previous = button(frame, "‹", 30, "TOPRIGHT", -218, -36, function()
        selected, follow, armed = math.max(1, selected - 1), false, false
        update()
    end)
    frame.next = button(frame, "›", 30, "TOPRIGHT", -184, -36, function()
        selected, follow, armed = math.min(#floors, selected + 1), false, false
        update()
    end)
    frame.follow = button(frame, "К себе", 64, "TOPRIGHT", -116, -36, function() follow, armed = true, false update() end)
    frame.mark = button(frame, "Я здесь", 100, "TOPRIGHT", -12, -36, function() armed = not armed update() end)
    local canvas = CreateFrame("Frame", nil, frame)
    canvas:SetPoint("TOPLEFT", 16, -66)
    canvas:SetSize(WIDTH, HEIGHT)
    canvas:EnableMouse(true)
    canvas:SetScript("OnMouseDown", function(self, mouse) if mouse == "LeftButton" then markHere(self) end end)
    local fill = color(canvas, "BACKGROUND", .048, .095, .102)
    fill:SetAllPoints()
    frame.canvas, frame.tiles, frame.rooms, frame.edges = canvas, {}, {}, {}
    local overlay = CreateFrame("Frame", nil, canvas)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(canvas:GetFrameLevel() + 10)
    frame.dot = overlay:CreateTexture(nil, "OVERLAY")
    frame.dot:SetTexture("Interface\\Buttons\\UI-RadioButton")
    frame.dot:SetTexCoord(.25, .5, 0, 1)
    frame.dot:Hide()
    frame.hint = label(frame, "GameFontHighlightSmall", "BOTTOMLEFT", 16, 32)
    frame.hint:SetWidth(WIDTH)
    frame.hint:SetJustifyH("LEFT")
    frame.status = label(frame, "GameFontNormalSmall", "BOTTOMLEFT", 16, 12)
    frame.status:SetWidth(WIDTH)
    frame.status:SetJustifyH("LEFT")
    frame:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + delta
        if elapsed < .4 then return end
        elapsed = 0
        update()
    end)
    frame:SetScript("OnEvent", function(_, event, _, encounter)
        boss = event == "ENCOUNTER_START" and readable(encounter) and encounter or nil
        if frame:IsShown() then update() end
    end)
    frame:RegisterEvent("ENCOUNTER_START")
    frame:RegisterEvent("ENCOUNTER_END")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:Hide()
    return frame
end

function addon.ToggleDungeonMap(db)
    saved = db
    if not window then window = makeWindow() end
    if window:IsShown() then
        window:Hide()
    else
        elapsed, rendered = 0, nil
        update()
        window:Show()
    end
end

function addon.HideDungeonMap()
    if window then window:Hide() end
end
