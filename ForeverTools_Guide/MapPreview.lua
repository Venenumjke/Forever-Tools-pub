-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...
local preview, marker

local function hideMarker()
    preview = nil
    if marker then marker:Hide() end
end

addon.ClearMapPoint = hideMarker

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

-- RXPGuides 4.11 exports the displayed steps on RXPFrame. Read the main
-- active card, even when its arrow is unavailable or another route owns SPF.
function addon.CurrentRestedXPStep()
    local steps = RXPFrame and RXPFrame.activeSteps
    if type(steps) ~= "table" then return end
    for index = #steps, 1, -1 do
        local step = steps[index]
        if type(step) == "table" and step.active and not step.sticky and not step.tip and
           type(step.index) == "number" then
            return step
        end
    end
end

local function restedXPPoint(element)
    if type(element) ~= "table" or element.skip then return end
    local map, x, y = element.zone, element.x, element.y
    if type(map) ~= "number" or map <= 0 or map % 1 ~= 0 or
       type(x) ~= "number" or type(y) ~= "number" or
       not (x >= 0 and x <= 100 and y >= 0 and y <= 100) or (x == 0 and y == 0) then
        return
    end
    return { map = map, x = x / 100, y = y / 100 }
end

function addon.RestedXPPoint(step)
    local arrow = RXPG_ARROW and RXPG_ARROW.element
    if type(arrow) == "table" and arrow.step == step then
        local point = restedXPPoint(arrow)
        if point then return point end
    end
    local firstPoint
    for _, element in ipairs(type(step.elements) == "table" and step.elements or {}) do
        local point = restedXPPoint(element)
        if point then
            if element.tag == "goto" and not element.lowPrio then return point end
            firstPoint = firstPoint or point
        end
    end
    return firstPoint
end

function addon.ShowRestedXPPoint()
    local step = addon.CurrentRestedXPStep()
    if not step then return false, "Откройте текущий шаг RestedXP." end
    local point = addon.RestedXPPoint(step)
    if point then return addon.ShowMapPoint(point) end
    return false, "У текущего шага RestedXP нет точки на карте."
end
