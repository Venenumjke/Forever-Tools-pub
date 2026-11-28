local _, addon = ...

local TEMPLE_ID = 109
local TEMPLE_TEXTURE = "Interface\\AddOns\\Atlas\\Images\\Atlas_ClassicWoW\\CL_TheSunkenTemple.blp"

-- Atlas supplies one image with two plans placed side by side. Clip the two
-- plans into separate pages, leaving out the neighboring plan on each page.
local pages = {
    { name = "Верхние залы", left = 131, top = 0, width = 376, height = 351,
      pieces = { {131, 0, 507, 244}, {219, 244, 507, 351} } },
    { name = "Нижние залы", left = 16, top = 186, width = 201, height = 281,
      pieces = { {16, 186, 129, 244}, {16, 244, 217, 467} } },
}

-- Pixel positions identify rooms on the Atlas drawing and do not imply a
-- character position inside that room. Rings span too much area for a dot.
local rooms = {
    { 1, 406, 307, "Чертог Дремлющего", "Chamber of the Dreamer" },
    { 1, 461, 153, "Обитель Избранного", "Lair of the Chosen" },
    { 1, 170, 153, "Святилище Падшего Бога", "Sanctum of the Fallen God" },
    { 1, nil, nil, "Зал Проклятых", "Hall of the Cursed" },
    { 1, nil, nil, "Жертвенный колодец", "Яма Жертвоприношений", "The Pit of Sacrifice" },
    { 2, nil, nil, "Зал Змей", "Hall of Serpents" },
    { 2, 117, 356, "Мусорная яма", "Яма Отбросов", "The Pit of Refuse" },
}

local roomByName = {}
for _, room in ipairs(rooms) do
    for index = 4, #room do roomByName[room[index]] = room end
end

local temple, selectedPage, following, openedMap

local function visibleText(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return type(value) == "string" and value ~= "" and value or nil
end

local function insideTemple()
    if not GetInstanceInfo then return false end
    local _, kind, _, _, _, _, _, instanceID = GetInstanceInfo()
    if issecretvalue and issecretvalue(instanceID) then return false end
    return visibleText(kind) == "party" and instanceID == TEMPLE_ID
end

local function drawTemple()
    if not insideTemple() then
        temple:Hide()
        return
    end

    local subzone = visibleText(GetSubZoneText and GetSubZoneText())
    local minimapZone = visibleText(GetMinimapZoneText and GetMinimapZoneText())
    local room = roomByName[subzone] or roomByName[minimapZone]
    if following and room then selectedPage = room[1] end

    local page = pages[selectedPage]
    local scale = math.min(562 / page.width, 383 / page.height)
    local offsetX = (562 - page.width * scale) / 2
    local offsetY = (383 - page.height * scale) / 2
    for index, piece in ipairs(page.pieces) do
        local left, top, right, bottom = piece[1], piece[2], piece[3], piece[4]
        local tile = temple.tiles[index]
        tile:ClearAllPoints()
        tile:SetPoint("TOPLEFT", temple.canvas, "TOPLEFT",
            offsetX + (left - page.left) * scale, -(offsetY + (top - page.top) * scale))
        tile:SetSize((right - left) * scale, (bottom - top) * scale)
        tile:SetTexCoord(left / 512, right / 512, top / 512, bottom / 512)
    end
    temple.tabs[1]:SetEnabled(selectedPage ~= 1)
    temple.tabs[2]:SetEnabled(selectedPage ~= 2)
    temple.follow:SetEnabled(not following)

    temple.marker:Hide()
    if room and room[1] == selectedPage and room[2] then
        temple.marker:ClearAllPoints()
        temple.marker:SetPoint("CENTER", temple.canvas, "TOPLEFT",
            offsetX + (room[2] - page.left) * scale, -(offsetY + (room[3] - page.top) * scale))
        temple.marker:Show()
    end
    if room then
        local suffix = room[1] ~= selectedPage and ("  •  " .. pages[room[1]].name) or ""
        temple.status:SetText("Ваше помещение: " .. room[4] .. suffix)
    elseif subzone then
        temple.status:SetText("Помещение: " .. subzone .. "  •  этаж не определён")
    else
        temple.status:SetText("Выберите этаж по вкладкам.")
    end
end

local function makeTemple()
    local frame = CreateFrame("Frame", "ForeverToolsTempleMap", UIParent, "BackdropTemplate")
    frame:SetSize(602, 486)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 16,
        insets = { left = 5, right = 5, top = 5, bottom = 5 },
    })
    frame:SetBackdropColor(.08, .10, .10, .98)
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -8, -8)
    if UISpecialFrames then table.insert(UISpecialFrames, frame:GetName()) end

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 20, -17)
    title:SetText("Храм Атал’Хаккара")

    local function tab(label, x, width, onClick)
        local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        button:SetSize(width, 23)
        button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -42)
        button:SetText(label)
        button:SetScript("OnClick", onClick)
        return button
    end
    frame.tabs = {}
    for index, page in ipairs(pages) do
        frame.tabs[index] = tab(page.name, 20 + (index - 1) * 146, 138, function()
            selectedPage, following = index, false
            drawTemple()
        end)
    end
    frame.follow = tab("К себе", 484, 98, function()
        following = true
        drawTemple()
    end)

    local canvas = CreateFrame("Frame", nil, frame)
    canvas:SetPoint("TOPLEFT", 20, -70)
    canvas:SetSize(562, 383)
    frame.canvas = canvas
    frame.tiles = {}
    for index = 1, #pages[1].pieces do
        local tile = canvas:CreateTexture(nil, "ARTWORK")
        tile:SetTexture(TEMPLE_TEXTURE)
        frame.tiles[index] = tile
    end
    frame.marker = canvas:CreateTexture(nil, "OVERLAY")
    frame.marker:SetSize(30, 30)
    frame.marker:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.status:SetPoint("BOTTOMLEFT", 20, 16)
    frame.status:SetWidth(375)
    frame.status:SetJustifyH("LEFT")
    local credit = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    credit:SetPoint("BOTTOMRIGHT", -20, 16)
    credit:SetText("Карта: Atlas Forever (Niflheim)")
    credit:SetTextColor(.70, .70, .70)

    frame:RegisterEvent("ZONE_CHANGED")
    frame:RegisterEvent("ZONE_CHANGED_INDOORS")
    frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:SetScript("OnEvent", function(self)
        if self:IsShown() then drawTemple() end
    end)
    frame:Hide()
    return frame
end

function addon.HideDungeonMap()
    if openedMap then openedMap:Hide() end
    openedMap = nil
end

function addon.ToggleDungeonMap()
    if openedMap and openedMap:IsShown() then
        addon.HideDungeonMap()
        return false
    end
    openedMap = nil

    if insideTemple() then
        if not C_AddOns or not C_AddOns.IsAddOnLoaded or not C_AddOns.IsAddOnLoaded("Atlas") then
            return false, "Для отдельных планов Храма установите Atlas Forever."
        end
        temple = temple or makeTemple()
        selectedPage, following = 1, true
        drawTemple()
        temple:Show()
        openedMap = temple
        return true
    end

    local dungeonRoutes = ForeverDungeonRoutes
    if not dungeonRoutes or type(dungeonRoutes.ToggleWindow) ~= "function" then
        return false, "Для карты подземелий установите Forever Dungeon Routes."
    end
    if dungeonRoutes.db and dungeonRoutes.db.locate then
        return false, "Выключите определение точной позиции в настройках Forever Dungeon Routes."
    end
    dungeonRoutes:ToggleWindow()
    local window = ForeverDungeonRoutesFrame
    if not window or not window:IsShown() then return false end
    openedMap = window
    return true
end
