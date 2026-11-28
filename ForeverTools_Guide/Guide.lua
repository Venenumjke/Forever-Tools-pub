-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local addonName, addon = ...
local OWNER = addonName
local route
local db
local panel
local navigationStep
local navigationMessage = ""
local refreshQueued = false

local function pathAPI()
    local api = ShortestPathForever and ShortestPathForever.API
    if not api or (api.version ~= 1 and api.version ~= 2) or type(api.Navigate) ~= "function" then
        return nil
    end
    return api
end

local function clearNavigation()
    if navigationStep then
        local api = pathAPI()
        if api and type(api.Cancel) == "function" then api.Cancel(OWNER) end
    end
    navigationStep = nil
end

local function questDone(step)
    if not step.questID then return false end
    local log = C_QuestLog
    if not log then return false end
    if log.IsQuestFlaggedCompleted and log.IsQuestFlaggedCompleted(step.questID) then
        return true
    end
    if step.action == "accept" then
        return log.IsOnQuest and log.IsOnQuest(step.questID) or false
    end
    if step.action == "complete" then
        if step.objective and log.GetQuestObjectives then
            local objectives = log.GetQuestObjectives(step.questID)
            local objective = objectives and objectives[step.objective]
            if objective and objective.finished then return true end
        end
        return log.ReadyForTurnIn and log.ReadyForTurnIn(step.questID) or false
    end
    return false
end

local function currentStep()
    return route.steps[db.index]
end

local function updatePanel()
    if not panel then return end
    panel.title:SetText("Forever Tools: " .. route.title)
    local step = currentStep()
    if step then
        panel.progress:SetText(("Шаг %d из %d"):format(db.index, #route.steps))
        panel.heading:SetText(step.title)
        panel.note:SetText(step.note)
    else
        panel.progress:SetText("Маршрут завершён")
        panel.heading:SetText(route.title)
        panel.note:SetText("Проверьте журнал заданий перед входом в подземелье.")
    end
    panel.status:SetText(navigationMessage)
    panel.previous:SetEnabled(db.index > 1)
    panel.next:SetEnabled(step ~= nil)
    panel.navigate:SetEnabled(step ~= nil)
end

local function navigate(force)
    if not db.enabled then return end
    local step = currentStep()
    if not step then
        navigationMessage = ""
        return
    end
    if navigationStep == db.index and not force then return end
    if not step.map then
        navigationMessage = "Для этого шага нет проверенной точки на карте."
        return
    end
    if UnitFactionGroup("player") ~= route.faction then
        navigationMessage = "Этот пробный маршрут предназначен для Альянса."
        return
    end
    if UnitLevel("player") < route.minLevel then
        navigationMessage = ("Для маршрута нужен уровень %d."):format(route.minLevel)
        return
    end
    local api = pathAPI()
    if not api then
        navigationMessage = "Для пути установите Shortest Path Forever."
        return
    end
    local kind = step.action == "accept" and "pickup" or
                 step.action == "turnin" and "turnin" or "objective"
    local ok = api.Navigate(OWNER, step.map, step.x, step.y, step.title, kind)
    if ok then
        navigationStep = db.index
        navigationMessage = "Путь передан Shortest Path Forever."
    else
        navigationMessage = "Путь пока недоступен; повторите после боя или загрузки карты."
    end
end

local function refresh()
    if not db then return end
    if not db.manual then
        local changed = false
        while currentStep() and questDone(currentStep()) do
            db.index = db.index + 1
            changed = true
        end
        if changed then
            if not currentStep() then
                navigationMessage = ""
            end
            clearNavigation()
        end
    end
    navigate(false)
    updatePanel()
end

local function queueRefresh()
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(.2, function()
        refreshQueued = false
        refresh()
    end)
end

local function button(parent, label, x, action)
    local control = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    control:SetSize(92, 24)
    control:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, 18)
    control:SetText(label)
    control:SetScript("OnClick", action)
    return control
end

local function makePanel()
    panel = CreateFrame("Frame", "ForeverToolsGuideFrame", UIParent, "BackdropTemplate")
    panel:SetSize(440, 215)
    panel:SetPoint("CENTER")
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        edgeSize = 16,
        insets = { left = 5, right = 5, top = 5, bottom = 5 },
    })

    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    panel.title:SetPoint("TOPLEFT", 18, -15)
    panel.title:SetWidth(400)
    panel.title:SetJustifyH("LEFT")

    panel.progress = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.progress:SetPoint("TOPLEFT", panel.title, "BOTTOMLEFT", 0, -9)
    panel.heading = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.heading:SetPoint("TOPLEFT", panel.progress, "BOTTOMLEFT", 0, -8)
    panel.note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    panel.note:SetPoint("TOPLEFT", panel.heading, "BOTTOMLEFT", 0, -5)
    panel.note:SetWidth(400)
    panel.note:SetJustifyH("LEFT")
    panel.note:SetJustifyV("TOP")
    panel.status = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.status:SetPoint("BOTTOMLEFT", 18, 50)
    panel.status:SetWidth(400)
    panel.status:SetJustifyH("LEFT")

    panel.previous = button(panel, "Назад", 18, function()
        db.index = math.max(1, db.index - 1)
        db.manual = true
        clearNavigation()
        refresh()
    end)
    panel.next = button(panel, "Дальше", 116, function()
        db.index = math.min(#route.steps + 1, db.index + 1)
        db.manual = false
        clearNavigation()
        refresh()
    end)
    panel.navigate = button(panel, "Маршрут", 214, function()
        navigate(true)
        updatePanel()
    end)
    button(panel, "Закрыть", 312, function() panel:Hide() end)
    panel:Hide()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        if type(ForeverToolsGuideDB) ~= "table" then ForeverToolsGuideDB = {} end
        db = ForeverToolsGuideDB
        if not addon.routes[db.route] then
            db.route = addon.routeOrder[1]
            db.index = 1
            db.manual = false
        end
        route = addon.routes[db.route]
        if type(db.index) ~= "number" or db.index ~= math.floor(db.index) or
           db.index < 1 or db.index > #route.steps + 1 then
            db.index = 1
        end
        db.enabled = db.enabled == true
        makePanel()
        if db.enabled then panel:Show() end
        events:RegisterEvent("QUEST_ACCEPTED")
        events:RegisterEvent("QUEST_TURNED_IN")
        events:RegisterEvent("QUEST_LOG_UPDATE")
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
        refresh()
    else
        queueRefresh()
    end
end)

SLASH_FOREVERTOOLSGUIDE1 = "/ftguide"
SlashCmdList.FOREVERTOOLSGUIDE = function(input)
    if not db then return end
    local selected = input:match("^route%s+(%S+)$")
    if selected then
        if not addon.routes[selected] then
            print("Forever Tools: неизвестный маршрут. /ftguide list")
            return
        end
        db.route = selected
        route = addon.routes[selected]
        db.index = 1
        db.manual = false
        clearNavigation()
        navigationMessage = ""
        panel:Show()
        db.enabled = true
        refresh()
    elseif input == "list" then
        for _, key in ipairs(addon.routeOrder) do
            print(("Forever Tools: %s — %s"):format(key, addon.routes[key].title))
        end
    elseif input == "reset" then
        db.index = 1
        db.manual = false
        clearNavigation()
        refresh()
    elseif input == "stop" then
        clearNavigation()
        db.enabled = false
        panel:Hide()
    else
        if panel:IsShown() then
            panel:Hide()
        else
            panel:Show()
            db.enabled = true
        end
        refresh()
    end
end
