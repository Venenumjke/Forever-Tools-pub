-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...
local preview, marker

local function hideMarker()
    preview = nil
    if marker then marker:Hide() end
end

local function updateMarker()
    if not marker or not preview then return end
    if WorldMapFrame:GetMapID() ~= preview.map then
        hideMarker()
        return
    end
    local canvas = WorldMapFrame:GetCanvas()
    local width, height = canvas:GetSize()
    marker:ClearAllPoints()
    marker:SetPoint("CENTER", canvas, "TOPLEFT", preview.x * width, -preview.y * height)
    marker:Show()
end

local function makeMarker(map)
    local canvas = map:GetCanvas()
    marker = CreateFrame("Frame", nil, canvas)
    marker:SetSize(16, 16)
    marker:SetFrameLevel(canvas:GetFrameLevel() + 25)
    local outline = marker:CreateTexture(nil, "BACKGROUND")
    outline:SetAllPoints()
    outline:SetColorTexture(.14, .11, .08, 1)
    outline:SetRotation(math.pi / 4)
    local fill = marker:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("TOPLEFT", 3, -3)
    fill:SetPoint("BOTTOMRIGHT", -3, 3)
    fill:SetColorTexture(1, .77, .25, 1)
    fill:SetRotation(math.pi / 4)
    marker:Hide()
    map:HookScript("OnHide", hideMarker)
    if hooksecurefunc and type(map.OnMapChanged) == "function" then
        hooksecurefunc(map, "OnMapChanged", updateMarker)
    end
    canvas:HookScript("OnSizeChanged", updateMarker)
end

function addon.ShowMapPoint(point)
    if not point or type(point.map) ~= "number" or type(point.x) ~= "number" or type(point.y) ~= "number" or
       not (point.x >= 0 and point.x <= 1 and point.y >= 0 and point.y <= 1) then
        return false, "У этого шага нет точки на карте."
    end
    if InCombatLockdown and InCombatLockdown() then
        return false, "Откройте карту после боя."
    end
    local map = WorldMapFrame
    if not map or type(map.GetCanvas) ~= "function" then
        return false, "Карта мира пока недоступна."
    end
    hideMarker()
    if ForeverCore and type(ForeverCore.Open) == "function" and ShortestPathForever then
        if not ForeverCore.Open("ShortestPathForever", point.map) then
            return false, "Клиент не открыл эту карту."
        end
    else
        if not map:IsShown() then ShowUIPanel(map) end
        map:SetMapID(point.map)
    end
    if not map:IsShown() or map:GetMapID() ~= point.map then
        return false, "Клиент не открыл эту карту."
    end
    if not marker then makeMarker(map) end
    preview = point
    updateMarker()
    return true
end

function addon.ShowRestedXPPoint()
    local api = ShortestPathForever and ShortestPathForever.API
    local journey = api and (api.version == 1 or api.version == 2) and
        type(api.Journey) == "function" and api.Journey()
    if not journey or journey.owner ~= "RestedXP" then
        return false, "Сделайте шаг RestedXP текущим и включите его сопровождение в /path."
    end
    return addon.ShowMapPoint(journey.goal)
end
