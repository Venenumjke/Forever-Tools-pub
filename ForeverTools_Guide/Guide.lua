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
local transitions = {}
local refreshSource = "PLAYER_LOGIN"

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

local function questIsOn(questID)
    local log = C_QuestLog
    return log and type(log.IsOnQuest) == "function" and log.IsOnQuest(questID) == true or false
end

local function questDone(step)
    if not step.questID then return false, "no_quest" end
    local log = C_QuestLog
    if not log then return false, "no_quest_log" end
    if log.IsQuestFlaggedCompleted and log.IsQuestFlaggedCompleted(step.questID) then
        return true, "completed_flag"
    end
    if step.action == "accept" then
        return questIsOn(step.questID), "in_journal"
    end
    if step.action == "complete" then
        if step.objective and log.GetQuestObjectives then
            local objectives = log.GetQuestObjectives(step.questID)
            local objective = objectives and objectives[step.objective]
            if objective and objective.finished then return true, "objective_finished" end
        end
        return log.ReadyForTurnIn and log.ReadyForTurnIn(step.questID) == true or false, "ready_for_turnin"
    end
    return false, "not_complete"
end

local function currentStep()
    return route.steps[db.index]
end

local function pathOwner()
    local api = pathAPI()
    if not api or type(api.JourneyState) ~= "function" then return nil end
    local state = api.JourneyState()
    return type(state) == "table" and state.owner or nil
end

local function pickupBefore(questID)
    for index = db.index - 1, 1, -1 do
        local candidate = route.steps[index]
        if candidate.action == "accept" and candidate.questID == questID then
            return candidate, index
        end
    end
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
    local status = navigationMessage
    local owner = pathOwner()
    if db.enabled and navigationStep and owner and owner ~= OWNER then
        status = "Shortest Path сейчас ведёт " .. owner .. ". Нажмите «Маршрут» или проверьте настройки."
    end
    panel.status:SetText(status)
    panel.previous:SetEnabled(db.index > 1)
    panel.next:SetEnabled(step ~= nil)
    panel.navigate:SetEnabled(step ~= nil)
    panel.pause:SetEnabled(db.enabled)
end

local function navigate(force)
    if not db.enabled then return end
    local step = currentStep()
    if not step then
        navigationMessage = ""
        return
    end
    local target = step
    local pickupIndex
    if step.questID and (step.action == "complete" or step.action == "turnin") and
       not questIsOn(step.questID) then
        target, pickupIndex = pickupBefore(step.questID)
        if not target then
            clearNavigation()
            navigationMessage = "Сначала возьмите задание «" .. step.title .. "»; точка получения неизвестна."
            return
        end
    end
    local key = tostring(db.index) .. (pickupIndex and (":pickup:" .. pickupIndex) or ":step")
    if navigationStep == key and not force then return end
    if navigationStep and navigationStep ~= key then clearNavigation() end
    if not target.map then
        navigationMessage = pickupIndex and "Сначала возьмите задание; точка получения не проверена." or
                            "Для этого шага нет проверенной точки на карте."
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
    local kind = target.action == "accept" and "pickup" or
                 target.action == "turnin" and "turnin" or "objective"
    local title = pickupIndex and ("Возьмите: " .. target.title) or target.title
    local ok = api.Navigate(OWNER, target.map, target.x, target.y, title, kind)
    if ok then
        navigationStep = key
        navigationMessage = pickupIndex and "Сначала возьмите задание; путь ведёт к месту получения." or
                                            "Путь передан Shortest Path Forever."
    else
        navigationMessage = "Путь пока недоступен; повторите после боя или загрузки карты."
    end
end

local function refresh()
    if not db then return end
    local owner = navigationStep and pathOwner()
    if db.enabled and owner and owner ~= OWNER then
        navigationStep = nil
        db.enabled = false
        navigationMessage = "Другой аддон ведёт маршрут: " .. owner .. ". Нажмите «Вернуться» после своих дел."
        updatePanel()
        return
    end
    if not db.enabled then
        updatePanel()
        return
    end
    if not db.manual then
        local changed = false
        while currentStep() do
            local step = currentStep()
            local done, reason = questDone(step)
            if not done then break end
            transitions[#transitions + 1] = ("%d → %d: %s (%s, задание %s, событие %s)"):format(
                db.index, db.index + 1, step.action, reason, tostring(step.questID), refreshSource)
            if #transitions > 8 then table.remove(transitions, 1) end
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

local function pauseGuide()
    clearNavigation()
    db.enabled = false
    navigationMessage = "Маршрут приостановлен. /ftguide — открыть, «Вернуться» — продолжить."
    panel:Hide()
end

local function makePanel()
    panel = CreateFrame("Frame", "ForeverToolsGuideFrame", UIParent, "BackdropTemplate")
    panel:SetSize(540, 215)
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
    panel.title:SetWidth(500)
    panel.title:SetJustifyH("LEFT")

    panel.progress = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.progress:SetPoint("TOPLEFT", panel.title, "BOTTOMLEFT", 0, -9)
    panel.heading = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.heading:SetPoint("TOPLEFT", panel.progress, "BOTTOMLEFT", 0, -8)
    panel.note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    panel.note:SetPoint("TOPLEFT", panel.heading, "BOTTOMLEFT", 0, -5)
    panel.note:SetWidth(500)
    panel.note:SetJustifyH("LEFT")
    panel.note:SetJustifyV("TOP")
    panel.status = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.status:SetPoint("BOTTOMLEFT", 18, 50)
    panel.status:SetWidth(500)
    panel.status:SetJustifyH("LEFT")

    panel.previous = button(panel, "Назад", 18, function()
        db.index = math.max(1, db.index - 1)
        db.manual = true
        clearNavigation()
        refreshSource = "manual_previous"
        refresh()
    end)
    panel.next = button(panel, "Дальше", 116, function()
        db.index = math.min(#route.steps + 1, db.index + 1)
        db.manual = false
        clearNavigation()
        refreshSource = "manual_next"
        refresh()
    end)
    panel.navigate = button(panel, "Вернуться", 214, function()
        db.enabled = true
        clearNavigation()
        refreshSource = "manual_return"
        refresh()
    end)
    button(panel, "Закрыть", 312, function() panel:Hide() end)
    panel.pause = button(panel, "Отойти", 410, pauseGuide)
    panel:Hide()
end

local function togglePanel()
    if panel:IsShown() then
        panel:Hide()
    else
        updatePanel()
        panel:Show()
    end
end

local function makeMinimapButton()
    if not Minimap then return end
    local control = CreateFrame("Button", "ForeverToolsGuideMinimapButton", Minimap)
    control:SetSize(32, 32)
    control:SetFrameStrata("MEDIUM")
    control:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    control:RegisterForDrag("LeftButton")

    local function positionButton(angle)
        control:ClearAllPoints()
        local radiusX = Minimap:GetWidth() / 2 + 6
        local radiusY = Minimap:GetHeight() / 2 + 6
        control:SetPoint("CENTER", Minimap, "CENTER", radiusX * math.cos(angle), radiusY * math.sin(angle))
    end

    local function followCursor()
        local centerX, centerY = Minimap:GetCenter()
        if not centerX or not centerY then return end
        local cursorX, cursorY = GetCursorPosition()
        local scale = Minimap:GetEffectiveScale()
        local x, y = cursorX / scale - centerX, cursorY / scale - centerY
        if x == 0 and y == 0 then return end
        local angle = math.atan2(y, x)
        positionButton(angle)
        db.minimapAngle = angle
    end

    if type(db.minimapAngle) == "number" then
        positionButton(db.minimapAngle)
    else
        control:SetPoint("TOPLEFT", Minimap, "TOPLEFT", -8, 8)
    end

    local icon = control:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER")
    icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
    icon:SetTexCoord(.08, .92, .08, .92)

    local border = control:CreateTexture(nil, "OVERLAY")
    border:SetSize(54, 54)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    control:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local dragged = false
    control:SetScript("OnMouseDown", function() dragged = false end)
    control:SetScript("OnDragStart", function(self)
        dragged = true
        if GameTooltip then GameTooltip:Hide() end
        followCursor()
        self:SetScript("OnUpdate", followCursor)
    end)
    control:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        followCursor()
    end)
    control:SetScript("OnClick", function(_, mouseButton)
        if dragged then return end
        if mouseButton == "RightButton" then
            pauseGuide()
        else
            togglePanel()
        end
    end)
    control:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Forever Tools")
        GameTooltip:AddLine("ЛКМ: открыть или скрыть гид", 1, 1, 1)
        GameTooltip:AddLine("ПКМ: отойти от маршрута", 1, 1, 1)
        GameTooltip:AddLine("Зажмите ЛКМ и перетащите значок", 1, 1, 1)
        GameTooltip:Show()
    end)
    control:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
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
        makeMinimapButton()
        if db.enabled then panel:Show() end
        events:RegisterEvent("QUEST_ACCEPTED")
        events:RegisterEvent("QUEST_TURNED_IN")
        events:RegisterEvent("QUEST_LOG_UPDATE")
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
        local api = pathAPI()
        if api and type(api.Subscribe) == "function" then
            api.Subscribe(function(changes)
                if changes.stop or changes.started or changes.changed or changes.ended then
                    refreshSource = "SPF_change"
                    queueRefresh()
                end
            end)
        end
        refresh()
    else
        refreshSource = event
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
        refreshSource = "route_command"
        refresh()
    elseif input == "list" then
        for _, key in ipairs(addon.routeOrder) do
            print(("Forever Tools: %s — %s"):format(key, addon.routes[key].title))
        end
    elseif input == "debug" then
        local step = currentStep()
        local log = C_QuestLog
        local questID = step and step.questID
        local onQuest = questID and questIsOn(questID) or false
        local completed = questID and log and log.IsQuestFlaggedCompleted and
                          log.IsQuestFlaggedCompleted(questID) == true or false
        local ready = questID and log and log.ReadyForTurnIn and
                      log.ReadyForTurnIn(questID) == true or false
        print(("Forever Tools: route=%s step=%d/%d action=%s questID=%s on=%s completed=%s ready=%s enabled=%s manual=%s SPF=%s event=%s"):format(
            db.route, db.index, #route.steps, step and step.action or "end", tostring(questID),
            tostring(onQuest), tostring(completed), tostring(ready), tostring(db.enabled),
            tostring(db.manual), tostring(pathOwner()), refreshSource))
        for index = math.max(1, #transitions - 4), #transitions do
            print("Forever Tools: " .. transitions[index])
        end
    elseif input == "reset" then
        db.index = 1
        db.manual = false
        clearNavigation()
        refreshSource = "reset_command"
        refresh()
    elseif input == "stop" then
        pauseGuide()
    elseif input == "resume" then
        db.enabled = true
        panel:Show()
        clearNavigation()
        refreshSource = "resume_command"
        refresh()
    else
        togglePanel()
        refresh()
    end
end
