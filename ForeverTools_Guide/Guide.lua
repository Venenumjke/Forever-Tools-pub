-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local addonName, addon = ...
local OWNER = addonName
local RESTED_XP = "RestedXP"
local route
local db
local progress
local order
local panel
local routeMenu
local shell, currentPage
local pages = {}
local openPage, closeWindow
local activities
local mapTarget
local destination
local destinationTitle
local navigationMessage = ""
local pauseMessage
local stopPlanning
local refresh
local selectRoute
local restedXP
local resumeAfterCombat
local refreshQueued = false
local transitions = {}
local refreshSource = "PLAYER_LOGIN"
local justTurnedIn = {}
local sourceRoutes = addon.sourceRoutes or addon.routes
addon.sourceRoutes = sourceRoutes

local function loadClassRoutes()
    local _, playerClass = UnitClass("player")
    local routes = {}
    for key, source in pairs(sourceRoutes) do
        local entry = source
        if source.addedSteps then
            entry = {}
            for field, value in pairs(source) do entry[field] = value end
            local steps, visits, positions = {}, {}, {}
            local fromCommon, fromShared, toShared = {}, {}, {}
            local common = 0
            for index, step in ipairs(source.steps) do
                if not step.added then common = common + 1 end
                if not step.classes or (playerClass and ("/" .. step.classes .. "/"):find("/" .. playerClass .. "/", 1, true)) then
                    local slot = #steps + 1
                    -- General steps keep the identifiers used in version 0.3.2.
                    local shared = step.added and (1000 + index) or common
                    steps[slot], positions[index] = step, slot
                    fromShared[shared], toShared[slot] = slot, shared
                    if not step.added then fromCommon[common] = slot end
                end
            end
            fromCommon[common + 1] = #steps + 1
            for index = common, 1, -1 do
                fromCommon[index] = fromCommon[index] or fromCommon[index + 1]
            end
            for first, last in pairs(source.visits or {}) do
                if positions[first] and positions[last] and positions[last] - positions[first] == last - first then
                    visits[positions[first]] = positions[last]
                end
            end
            entry.steps, entry.visits = steps, visits
            entry.fromCommon, entry.fromShared, entry.toShared = fromCommon, fromShared, toShared
        end
        routes[key] = entry
    end
    addon.routes = routes
end

local function migrateRouteProgress(entry, saved)
    if not entry.fromCommon or type(saved) ~= "table" or saved.addedSteps then return end
    local index = saved.index
    for first, planned in pairs(type(saved.planned) == "table" and saved.planned or {}) do
        if type(first) == "number" and type(index) == "number" and type(planned) == "table" and
           entry.fromCommon[planned[index - first + 1]] then
            index = planned[index - first + 1]
            break
        end
    end
    saved.index = entry.fromCommon[index] or 1
    saved.planned, saved.addedSteps = {}, true
end

function addon.SamePlace(a, b)
    return a and b and a.map == b.map and a.x == b.x and a.y == b.y
end

local function pathAPI()
    return addon.Travel
end

local function clearNavigation(ownedJourney)
    if destination or ownedJourney then
        local api = pathAPI()
        if api and type(api.Cancel) == "function" then api.Cancel(OWNER) end
    end
    destination, destinationTitle = nil, nil
end

local function cancelPlanning()
    if stopPlanning then stopPlanning() end
    stopPlanning = nil
end

local function questState(questID)
    local state = {}
    local log = C_QuestLog
    if not questID or not log then return state end
    state.turnedIn = justTurnedIn[questID] or (log.IsQuestFlaggedCompleted and log.IsQuestFlaggedCompleted(questID) == true)
    state.active = log.IsOnQuest and log.IsOnQuest(questID) == true
    if state.active then
        state.objectives = log.GetQuestObjectives and log.GetQuestObjectives(questID)
        for index, objective in ipairs(state.objectives or {}) do
            if objective.finished ~= true then
                state.firstUnfinished = state.firstUnfinished or index
                state.remaining = (state.remaining or 0) + 1
            end
        end
        if log.IsComplete then
            state.ready = log.IsComplete(questID) == true
        elseif log.ReadyForTurnIn then
            state.ready = not state.firstUnfinished and log.ReadyForTurnIn(questID) == true
        end
    end
    return state
end

local function questDone(step, state)
    if step.minLevel and UnitLevel("player") < step.minLevel then return true, "level" end
    if step.profession and GetProfessions and GetProfessionInfo then
        local lines = { MINING = 186, BLACKSMITHING = 164 }
        local qualified
        for _, index in pairs({GetProfessions()}) do
            local _, _, rank, _, _, _, skill = GetProfessionInfo(index)
            if skill == lines[step.profession] and type(rank) == "number" and rank >= step.skillRank then
                qualified = true
                break
            end
        end
        if not qualified then return true, "profession" end
    end
    if step.breadcrumbFor then
        local nextQuest = questState(step.breadcrumbFor)
        if nextQuest.active or nextQuest.turnedIn then return true, "breadcrumb" end
    end
    if step.skipUnlessOnQuest and not state.active then return true, "not_in_journal" end
    if state.turnedIn then
        return true, "completed_flag"
    end
    if step.action == "accept" then
        local itemCount = C_Item and C_Item.GetItemCount or GetItemCount
        if step.startItem and not state.active and itemCount and itemCount(step.startItem) == 0 then
            return true, "missing_item"
        end
        return state.active, "in_journal"
    end
    if step.action == "complete" and state.active then
        local objective = step.objective and state.objectives and state.objectives[step.objective]
        if objective and objective.finished == true then return true, "objective_finished" end
        return state.ready, "ready_for_turnin"
    end
    return false, "not_complete"
end

local function stepAt(index)
    return route.steps[order[index] or index]
end

local function currentStep()
    if restedXP then return restedXP.step end
    return stepAt(progress.index)
end

local function pathState()
    local api = pathAPI()
    if api and type(api.JourneyState) == "function" then
        return api.JourneyState()
    end
end

local function earlierStep(questID, action, objective)
    for index = progress.index - 1, 1, -1 do
        local step = stepAt(index)
        if step.action == action and step.questID == questID and step.objective == objective then
            return step
        end
    end
end

local function clientWaypoint(step, state)
    if not state.active or not C_QuestLog or not C_Map or not C_Map.GetBestMapForUnit then return end
    -- The journal reports a point for the quest as a whole. It can stand in
    -- for a numbered objective only when that is the sole unfinished one.
    if step.action == "complete" and
       (state.remaining ~= 1 or (step.objective and step.objective ~= state.firstUnfinished)) then return end
    if step.action ~= "complete" and step.action ~= "turnin" then return end
    local map = C_Map.GetBestMapForUnit("player")
    if not map then return end
    local x, y
    local log = C_QuestLog
    if log.GetNextWaypointForMap then
        x, y = log.GetNextWaypointForMap(step.questID, map)
    elseif log.GetNextWaypoint then
        local reportedMap, reportedX, reportedY = log.GetNextWaypoint(step.questID)
        if reportedMap == map then x, y = reportedX, reportedY end
    end
    if type(x) == "number" and type(y) == "number" and x >= 0 and x <= 1 and y >= 0 and y <= 1 and
       (x ~= 0 or y ~= 0) then
        return { map = map, x = x, y = y }
    end
end

local function describeStep(step, state, previous)
    if not step then return "Маршрут завершён", "", nil end
    previous = previous or earlierStep
    local start = step.action == "accept"
    local finish = step.action == "turnin"
    local goal = step.action == "complete"
    if state.turnedIn then return "Задание уже сдано", "", nil end
    if start then
        if state.active then return "Задание уже взято", "", nil end
        return "Возьмите задание", "", step
    end
    if (finish or goal or step.requiresQuest) and not state.active then
        local pickup = previous(step.questID, "accept")
        return "Сначала возьмите задание", "", pickup, pickup and pickup.note or "Задания нет в журнале."
    end
    if finish and state.ready then
        return "Сдайте задание", "Готово к сдаче.", step.map and step or clientWaypoint(step, state)
    end
    if goal or finish then
        local index = step.objective or state.firstUnfinished
        local objective = index and state.objectives and state.objectives[index]
        local text = objective and objective.text or ""
        if objective and text == "" and objective.numRequired and objective.numRequired > 0 then
            text = ("%d/%d"):format(objective.numFulfilled or 0, objective.numRequired)
        end
        if finish then
            local earlier = index and previous(step.questID, "complete", index)
            return "Сначала завершите цели задания", text, earlier or (step.added and step.map and step),
                earlier and earlier.note or (step.added and step.note) or "Сверьте оставшиеся цели в журнале."
        end
        return "Выполните цель задания", text, step.map and step or clientWaypoint(step, state)
    end
    return step.map and "Дойдите до точки, затем нажмите «Дальше»" or "Проверьте и нажмите «Дальше»", "", step
end

local function unavailableRoute()
    if UnitFactionGroup("player") ~= route.faction then
        return "Маршрут предназначен для Альянса."
    end
    if UnitLevel("player") < route.minLevel then
        return ("Для маршрута нужен уровень %d."):format(route.minLevel)
    end
end

local function updatePanel(step, status, objective, note)
    if not panel then return end
    panel.title:SetText(route.title)
    if step then
        if restedXP then
            panel.progress:SetText(("Шаг %d из %d · RestedXP"):format(restedXP.index, restedXP.total))
        else
            panel.progress:SetText(("Шаг %d из %d"):format(progress.index, #route.steps))
        end
        panel.heading:SetText(step.title)
        panel.action:SetText(status)
        panel.note:SetText(note or step.note)
        panel.objective:SetText(objective)
        panel.landmark:SetText(step.landmark or "")
    else
        panel.progress:SetText("Маршрут завершён")
        panel.heading:SetText("")
        panel.action:SetText("")
        panel.note:SetText("")
        panel.objective:SetText("")
        panel.landmark:SetText("")
    end
    panel.status:SetText(pauseMessage or navigationMessage)
    panel.previous:SetEnabled(not db.detour and not restedXP and progress.index > 1)
    panel.next:SetEnabled(not db.detour and not restedXP and step ~= nil)
    panel.navigate:SetEnabled(step ~= nil or db.detour == true)
    panel.navigate:SetText(db.enabled and "Обновить путь" or ((db.detour or progress.visited) and "Вернуться" or "Начать"))
    panel.pause:SetEnabled(not db.detour and (db.enabled or restedXP ~= nil))
    panel.map:SetEnabled(type(addon.ShowMapPoint) == "function" and mapTarget ~= nil and mapTarget.map ~= nil)
    panel.handins:SetEnabled(activities ~= nil)
    local ready = activities and activities.ReadyCount() or 0
    panel.handins:SetText(ready > 0 and ("Сдачи · %d"):format(ready) or "Готовые сдачи")
    panel.shared:SetEnabled(activities ~= nil and (not restedXP or restedXP.authored ~= nil))
end

local function navigate(step, target, state, force)
    local restriction = unavailableRoute()
    if not step or not target or not target.map or restriction then
        clearNavigation()
        navigationMessage = restriction or (step and "Путь к точке недоступен. Следуйте подсказке." or "")
        return
    end
    local api = pathAPI()
    if not api then
        navigationMessage = "Навигация пока недоступна."
        return
    end
    local action = target.action or step.action
    local kind = target.entrance and "dungeon" or
        (action == "accept" and "pickup" or (action == "turnin" and "turnin" or "objective"))
    local title = target.title or step.title
    if action == "accept" then title = "Взять: " .. title end
    if action == "turnin" then title = "Сдать: " .. title end

    if not force and addon.SamePlace(destination, target) then
        if state and state.owner == OWNER and destinationTitle ~= title and api.RenameStop then
            api.RenameStop(OWNER, 1, title)
        end
        destinationTitle = title
        if state and state.owner == OWNER then
            if state.failure then
                navigationMessage = "Путь недоступен. Проверьте карту или обновите путь."
            elseif state.blocked or state.pending or state.settling then
                navigationMessage = "Уточняем путь."
            else
                navigationMessage = "Путь построен."
            end
        elseif state and not state.busy then
            navigationMessage = api.Ended and api.Ended(OWNER) == "arrived" and
                "Точка достигнута. Проверьте действие в этом шаге." or "Путь завершён. Его можно обновить."
        end
        return
    end
    local ok
    if api.version == 2 and (api.minor or 0) >= 13 and type(api.NavigateRoute) == "function" then
        ok = api.NavigateRoute(OWNER, {{ map = target.map, x = target.x, y = target.y, title = title, kind = kind, hold = true }})
    else
        ok = api.Navigate(OWNER, target.map, target.x, target.y, title, kind)
    end
    if ok then
        destination, destinationTitle = target, title
        navigationMessage = "Путь построен."
    else
        clearNavigation()
        navigationMessage = "Путь пока недоступен. Обновите его после боя или загрузки карты."
    end
end

local function planCurrentVisits()
    local first = progress.index
    local last = route.visits and route.visits[first]
    if not last or progress.planned[first] or type(addon.PlanVisits) ~= "function" then return false end
    local api = pathAPI()
    if (InCombatLockdown and InCombatLockdown()) or unavailableRoute() or not api or
       api.version ~= 2 or (api.minor or 0) < 13 or
       type(api.Estimate) ~= "function" then return false end

    local pending, done = {}, {}
    for index = first, last do
        local step = route.steps[index]
        local state = questState(step.questID)
        if questDone(step, state) then
            done[#done + 1] = index
        elseif step.action == "turnin" and not state.ready then
            -- Leave a blocked group in the authored order.
            progress.planned[first] = true
            return false
        else
            pending[#pending + 1] = index
        end
    end
    if #pending < 2 then return false end
    local following = stepAt(last + 1)
    stopPlanning = addon.PlanVisits(api, route.steps, pending, following and following.map and following,
        function(indices)
            stopPlanning = nil
            progress.planned[first] = indices and done or true
            if indices then
                for _, index in ipairs(indices) do done[#done + 1] = index end
                for offset, index in ipairs(done) do order[first + offset - 1] = index end
            end
            refresh()
        end)
    if stopPlanning then
        clearNavigation()
    else
        progress.planned[first] = true
    end
    return stopPlanning ~= nil
end

local questActions = { accept = true, complete = true, turnin = true }

local function matchRestedXPStep(steps, active, point)
    local only, atPoint, count, pointCount = nil, nil, 0, 0
    local actions = {}
    for _, element in ipairs(active.elements or {}) do
        if not element.skip and questActions[element.tag] and element.questId then
            actions[#actions + 1] = element
        end
    end
    for index, step in ipairs(steps) do
        local samePoint = point and step.map == point.map and
            math.abs(step.x - point.x) < .000001 and math.abs(step.y - point.y) < .000001
        local match = #actions == 0 and samePoint and step.action == "info"
        for _, element in ipairs(actions) do
            if step.action == element.tag and step.questID == tonumber(element.questId) and
               (not step.objective or step.objective == tonumber(element.obj)) then
                match = true
                break
            end
        end
        if match then
            only, count = index, count + 1
            if samePoint then
                atPoint, pointCount = index, pointCount + 1
            end
        end
    end
    if count == 1 then return only end
    if pointCount == 1 then return atPoint end
end

local function matchingRestedXPRoute()
    local guide = RXP and RXP.currentGuide
    if not guide then return end
    for key, entry in pairs(addon.routes) do
        local source = entry.restedXP
        if source and source.group == guide.group and source.name == guide.name then
            return key, entry, guide
        end
    end
end

local function syncRestedXP()
    restedXP = nil
    local key, entry, guide = matchingRestedXPRoute()
    local active = addon.CurrentRestedXPStep()
    if not key or not active or not guide.steps or guide.steps[active.index] ~= active then return end
    cancelPlanning()
    if key ~= db.route then
        clearNavigation()
        selectRoute(key)
    end
    local point = addon.RestedXPPoint(active)
    local authored
    local step
    -- Both generated dungeon packages have one entry per source step.
    local version = entry.restedXP.version
    if version and version == guide.version and #guide.steps == #entry.steps then
        authored = active.index
    else
        authored = matchRestedXPStep(entry.steps, active, point)
    end
    if authored then
        step = entry.steps[authored]
        for index = 1, #entry.steps do
            if (order[index] or index) == authored then
                progress.index = index
                break
            end
        end
        progress.manual = false
        progress.visited = true
    else
        step = { title = "Подсказка RestedXP", action = "info" }
        for _, element in ipairs(active.elements or {}) do
            if element.textOnly and not element.skip and type(element.text) == "string" then
                step.note = element.text
                break
            end
        end
    end
    restedXP = {
        index = active.index, total = #guide.steps, authored = authored, point = point,
        step = step,
    }
end

local function setRestedXPShown(shown)
    if InCombatLockdown and InCombatLockdown() then return end
    local settings = RXP and RXP.settings
    local profile = settings and settings.profile
    if not profile or type(profile.showEnabled) ~= "boolean" or type(settings.ChatCommand) ~= "function" then return end
    -- In 4.11.40 both commands toggle the frames. Check the current state first.
    if profile.showEnabled == shown then return true end
    settings.ChatCommand(shown and "show" or "hide")
    return profile.showEnabled == shown, true
end

local function restedXPVisible()
    local profile = RXP and RXP.settings and RXP.settings.profile
    return profile and profile.showEnabled == true
end

local function pauseRestedXP(state)
    if matchingRestedXPRoute() ~= db.route then return end
    local hidden, changed = setRestedXPShown(false)
    if hidden and changed then db.restoreRestedXP = true end
    local api = pathAPI()
    if api and type(api.Cancel) == "function" and state and state.owner == RESTED_XP then
        api.Cancel(RESTED_XP)
    end
end

refresh = function(force)
    if not db then return end
    if not db.detour then syncRestedXP() end
    local state = pathState()
    if db.detour then pauseRestedXP(state) end
    local restedOwnsPath = restedXP and state and state.owner == RESTED_XP
    local followsRestedXP = restedXP and (restedXPVisible() or restedOwnsPath)
    local otherRoute = state and (state.busy or state.owner) and state.owner ~= OWNER and not restedOwnsPath
    if db.enabled and otherRoute and not force then
        cancelPlanning()
        destination, destinationTitle = nil, nil
        db.enabled = false
        pauseMessage = "Маршрут на паузе: активна другая цель. Нажмите «Вернуться»."
    end
    if db.enabled and not progress.manual and not restedXP then
        while not stopPlanning and currentStep() do
            -- An explicit restart may replace other guidance now. Planning is
            -- deferred in that case so the callback never takes it over later.
            if not otherRoute and planCurrentVisits() then break end
            local step = currentStep()
            local done, reason = questDone(step, questState(step.questID))
            if not done then break end
            transitions[#transitions + 1] = ("%d → %d: %s (%s, задание %s, событие %s)"):format(
                progress.index, progress.index + 1, step.action, reason, tostring(step.questID), refreshSource)
            if #transitions > 8 then table.remove(transitions, 1) end
            progress.index = progress.index + 1
        end
    end
    local step = currentStep()
    local quest = questState(step and step.questID)
    local action, objective, target, note = describeStep(step, quest)
    if restedXP then
        if step.action == "info" then action = "Следуйте подсказке RestedXP" end
        target = restedXP.point or (step.map and step) or clientWaypoint(step, quest)
        note = step.note
    end
    mapTarget = (restedXP and target) or (step and (step.map and step or target))
    if db.enabled then
        if followsRestedXP then
            clearNavigation()
            navigationMessage = "К текущему шагу ведёт RestedXP."
        elseif stopPlanning then
            navigationMessage = "Подбираем порядок ближайших остановок…"
        else
            navigate(step, target, state, force)
        end
    end
    updatePanel(step, action, objective, note)
end

local function queueRefresh()
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(.2, function()
        refreshQueued = false
        refresh()
        if activities then activities.Refresh() end
    end)
end

local function suspendGuide()
    cancelPlanning()
    local state = pathState()
    clearNavigation(state and state.owner == OWNER)
    db.enabled = false
    pauseMessage = "Маршрут на паузе. Нажмите «Вернуться», чтобы продолжить."
end

local function pauseGuide()
    if not db.detour then syncRestedXP() end
    db.detour = true
    resumeAfterCombat = nil
    suspendGuide()
    if activities then activities.Stop() end
    pauseRestedXP(pathState())
    if addon.ClearMapPoint then addon.ClearMapPoint() end
    closeWindow()
end

selectRoute = function(key)
    route, db.route = addon.routes[key], key
    progress = db.routes[key]
    if type(progress) ~= "table" then
        progress = {}
        db.routes[key] = progress
    end
    migrateRouteProgress(route, progress)
    local index = progress.index
    if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #route.steps + 1 then
        progress.index = 1
    end
    if type(progress.planned) ~= "table" then progress.planned = {} end
    order = {}
    for first, last in pairs(route.visits or {}) do
        local planned = progress.planned[first]
        if type(planned) == "table" then
            local seen = {}
            local valid = #planned == last - first + 1
            for _, stepIndex in ipairs(planned) do
                if type(stepIndex) ~= "number" or stepIndex % 1 ~= 0 or stepIndex < first or
                   stepIndex > last or seen[stepIndex] then
                    valid = false
                    break
                end
                seen[stepIndex] = true
            end
            if valid then
                for offset, stepIndex in ipairs(planned) do order[first + offset - 1] = stepIndex end
            else
                progress.planned[first] = nil
            end
        end
    end
end

local function resumeRoute(source)
    if db.detour and InCombatLockdown and InCombatLockdown() then
        resumeAfterCombat = source
        openPage(panel)
        pauseMessage = "Маршрут продолжится после боя."
        refresh()
        return
    end
    local returning = db.detour == true
    db.detour, resumeAfterCombat = nil, nil
    if activities then activities.Stop() end
    if db.restoreRestedXP and setRestedXPShown(true) then db.restoreRestedXP = nil end
    if returning and matchingRestedXPRoute() == db.route then
        local api = pathAPI()
        if api and type(api.ResumeRestedXP) == "function" then api.ResumeRestedXP() end
    end
    db.enabled = true
    progress.visited = true
    if not restedXP and progress.planned[progress.index] == true then progress.planned[progress.index] = nil end
    pauseMessage = nil
    refreshSource = source
    if source == "menu_route" then pages = {routeMenu} end
    openPage(panel)
    refresh(true)
end

local function startRoute(key, source)
    syncRestedXP()
    if restedXP and key ~= db.route then
        openPage(panel)
        refresh()
        panel.status:SetText("Выберите другой маршрут в RestedXP.")
        return
    end
    cancelPlanning()
    clearNavigation()
    selectRoute(key)
    resumeRoute(source)
end

local WINDOW_WIDTH, HEADER_HEIGHT = 646, 46

local function label(parent, font, width, x, y)
    local text = parent:CreateFontString(nil, "OVERLAY", font)
    text:SetPoint("TOPLEFT", x, y)
    text:SetWidth(width)
    text:SetJustifyH("LEFT")
    return text
end

local function button(parent, name, width, anchor, x, y, onClick, primary)
    local control = CreateFrame("Button", nil, parent, "BackdropTemplate")
    control:SetSize(width, 25)
    control:SetPoint(anchor, parent, anchor, x, y)
    control:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    local function paint(self, hover)
        local enabled = self:IsEnabled()
        if not enabled then
            self:SetBackdropColor(.10, .11, .12, 1)
            self:SetBackdropBorderColor(.20, .21, .22, 1)
        elseif primary then
            self:SetBackdropColor(hover and .36 or .26, hover and .27 or .19, .11, 1)
            self:SetBackdropBorderColor(.64, .46, .22, 1)
        else
            self:SetBackdropColor(hover and .20 or .13, hover and .19 or .14, hover and .18 or .15, 1)
            self:SetBackdropBorderColor(.36, .34, .30, 1)
        end
    end
    control:SetNormalFontObject(GameFontHighlightSmall)
    control:SetDisabledFontObject(GameFontDisableSmall)
    control:SetHighlightFontObject(GameFontNormalSmall)
    control:SetText(name)
    control:SetScript("OnClick", onClick)
    control:SetScript("OnEnter", function(self) paint(self, true) end)
    control:SetScript("OnLeave", function(self) paint(self, false) end)
    control:SetScript("OnEnable", function(self) paint(self, self:IsMouseOver()) end)
    control:SetScript("OnDisable", function(self) paint(self, false) end)
    paint(control, false)
    return control
end

local function showPage(page)
    if currentPage == page then return end
    if currentPage then currentPage:Hide() end
    currentPage = page
    shell:SetSize(WINDOW_WIDTH, page.contentHeight + HEADER_HEIGHT)
    shell.title:SetText(page.titleText)
    local canGoBack = #pages > 1
    shell.back:SetEnabled(canGoBack)
    if canGoBack then shell.back:Show() else shell.back:Hide() end
    shell.title:ClearAllPoints()
    shell.title:SetPoint("TOPLEFT", canGoBack and 109 or 18, -16)
    if page.refresh then page.refresh() end
    page:Show()
    shell:Show()
end

local function backPage()
    if #pages < 2 then return end
    pages[#pages] = nil
    showPage(pages[#pages])
end

openPage = function(page)
    for index, existing in ipairs(pages) do
        if existing == page then
            for offset = #pages, index + 1, -1 do pages[offset] = nil end
            showPage(page)
            return
        end
    end
    pages[#pages + 1] = page
    showPage(page)
end

closeWindow = function()
    shell:Hide()
end

local function makeShell()
    shell = CreateFrame("Frame", "ForeverToolsWindow", UIParent, "BackdropTemplate")
    shell:SetPoint("TOP", UIParent, "TOP", 0, -126)
    shell:SetFrameStrata("DIALOG")
    shell:SetClampedToScreen(true)
    shell:SetMovable(true)
    shell:EnableMouse(true)
    shell:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    shell:SetBackdropColor(.065, .07, .08, .98)
    shell:SetBackdropBorderColor(.39, .34, .25, 1)
    shell:SetScript("OnHide", function()
        if currentPage then currentPage:Hide() end
        currentPage, pages = nil, {}
    end)
    if UISpecialFrames then table.insert(UISpecialFrames, "ForeverToolsWindow") end

    local header = CreateFrame("Frame", nil, shell)
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(HEADER_HEIGHT - 1)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function() shell:StartMoving() end)
    header:SetScript("OnDragStop", function() shell:StopMovingOrSizing() end)
    local background = header:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(.115, .109, .093, 1)
    local rule = header:CreateTexture(nil, "BORDER")
    rule:SetPoint("BOTTOMLEFT")
    rule:SetPoint("BOTTOMRIGHT")
    rule:SetHeight(1)
    rule:SetColorTexture(.35, .30, .22, 1)
    shell.back = button(header, "Назад", 78, "LEFT", 15, 0, backPage)
    shell.title = label(header, "GameFontNormal", 482, 109, -16)
    local close = CreateFrame("Button", nil, header, "UIPanelCloseButton")
    close:SetPoint("RIGHT", -8, 0)
    close:SetScript("OnClick", closeWindow)
    shell.close = close
    shell:Hide()
end

local function makePage(name, height, title)
    local frame = CreateFrame("Frame", name, shell)
    frame:SetSize(WINDOW_WIDTH, height)
    frame:SetPoint("TOPLEFT", shell, "TOPLEFT", 0, -HEADER_HEIGHT)
    frame.contentHeight, frame.titleText = height, title
    frame:Hide()
    return frame
end

local function updateRouteMenu()
    for index, key in ipairs(addon.routeOrder) do
        local entry = addon.routes[key]
        local row = routeMenu.rows[index]
        local saved = db.routes[key]
        local step = saved and saved.index
        local started = saved and saved.visited
        local done = started and step and step > #entry.steps
        if restedXP and key == db.route then
            row.progress:SetText(("%d / %d · RestedXP"):format(restedXP.index, restedXP.total))
        elseif done then
            row.progress:SetText("Пройден")
        elseif started and step then
            row.progress:SetText(("%d / %d"):format(step, #entry.steps))
        else
            row.progress:SetText("Ур. " .. entry.minLevel)
        end
        row.select:SetText(done and "Открыть" or (started and "Продолжить" or "Начать"))
    end
end

local function showRouteMenu()
    if currentPage == routeMenu then updateRouteMenu() end
    openPage(routeMenu)
end

local function showGuide()
    openPage(panel)
    refresh()
end

local function toggleDungeonMap()
    local _, message = addon.ToggleDungeonMap(db.route, makePage, openPage, function(page)
        if currentPage ~= page then return end
        if #pages > 1 then backPage() else closeWindow() end
    end, button)
    if message then print("Forever Tools: " .. message) end
end

local function makePanel()
    panel = makePage("ForeverToolsGuideFrame", 324, "Forever Tools / Текущий шаг")
    panel.title = label(panel, "GameFontNormalLarge", 500, 18, -16)
    panel.progress = label(panel, "GameFontHighlightSmall", 610, 18, -43)
    panel.progress:SetTextColor(.70, .71, .73)
    panel.heading = label(panel, "GameFontNormal", 610, 18, -66)
    panel.action = label(panel, "GameFontHighlight", 610, 18, -88)
    panel.note = label(panel, "GameFontHighlightSmall", 610, 18, -113)
    panel.objective = label(panel, "GameFontHighlight", 610, 18, -160)
    panel.objective:SetTextColor(.65, 1, .68)
    panel.landmark = label(panel, "GameFontNormalSmall", 610, 18, -186)
    panel.status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.status:SetPoint("BOTTOMLEFT", 18, 80)
    panel.status:SetWidth(610)
    panel.status:SetJustifyH("LEFT")

    button(panel, "Маршруты", 104, "TOPRIGHT", -18, -12, showRouteMenu)
    panel.map = button(panel, "Показать на карте", 146, "BOTTOMLEFT", 18, 46, function()
        local ok, message = addon.ShowMapPoint(mapTarget)
        if not ok then panel.status:SetText(message) end
    end)
    panel.handins = button(panel, "Готовые сдачи", 124, "BOTTOMLEFT", 170, 46, function()
        if activities then activities.Handins() end
    end)
    panel.shared = button(panel, "Общая цель", 124, "BOTTOMLEFT", 300, 46, function()
        if activities and (not restedXP or restedXP.authored) then
            activities.Shared(db.route, order[progress.index] or progress.index)
        end
    end)
    button(panel, "Карта данжа", 120, "BOTTOMRIGHT", -18, 46, toggleDungeonMap)
    panel.previous = button(panel, "Пред. шаг", 92, "BOTTOMLEFT", 18, 18, function()
        if db.detour or restedXP then return end
        cancelPlanning()
        progress.index = math.max(1, progress.index - 1)
        progress.manual = true
        refreshSource = "manual_previous"
        refresh()
    end)
    panel.next = button(panel, "Дальше", 92, "BOTTOMLEFT", 116, 18, function()
        if db.detour or restedXP then return end
        cancelPlanning()
        progress.index = math.min(#route.steps + 1, progress.index + 1)
        progress.manual = false
        refreshSource = "manual_next"
        refresh()
    end, true)
    panel.navigate = button(panel, "Вернуться", 120, "BOTTOMLEFT", 214, 18, function()
        resumeRoute("manual_return")
    end, true)
    panel.pause = button(panel, "Отойти", 92, "BOTTOMRIGHT", -18, 18, pauseGuide)
end

local function makeRouteMenu()
    routeMenu = makePage("ForeverToolsGuideRouteMenu", 53 + #addon.routeOrder * 27, "Forever Tools / Маршруты")
    routeMenu.rows = {}
    routeMenu.refresh = updateRouteMenu
    button(routeMenu, "К шагу", 106, "TOPRIGHT", -18, -10, showGuide)
    for index, key in ipairs(addon.routeOrder) do
        local y = -48 - (index - 1) * 27
        if index % 2 == 1 then
            local row = routeMenu:CreateTexture(nil, "BACKGROUND")
            row:SetPoint("TOPLEFT", 12, y + 1)
            row:SetPoint("TOPRIGHT", -12, y + 1)
            row:SetHeight(27)
            row:SetColorTexture(.15, .15, .16, .38)
        end
        label(routeMenu, "GameFontHighlight", 400, 20, y - 4):SetText(addon.routes[key].title)
        routeMenu.rows[index] = {
            progress = label(routeMenu, "GameFontHighlightSmall", 92, 399, y - 5),
            select = button(routeMenu, "Начать", 114, "TOPRIGHT", -18, y, function()
                startRoute(key, "menu_route")
            end),
        }
    end
end

local function togglePanel()
    if shell:IsShown() then
        closeWindow()
    else
        showGuide()
    end
end

local function toggleRouteMenu()
    if routeMenu:IsShown() then
        closeWindow()
    else
        showRouteMenu()
    end
end

local function showRestedXPMap(button)
    if not addon.ShowRestedXPPoint then return end
    local ok, message = addon.ShowRestedXPPoint()
    if not ok then
        if button and UIErrorsFrame then
            UIErrorsFrame:AddMessage(message, 1, .82, .2)
        else
            print("Forever Tools: " .. message)
        end
    end
end

local function makeRestedXPMapButton()
    if not RXPFrame or not addon.ShowRestedXPPoint then return end
    local themed = RXPV2GuideWindow and RXPV2GuideWindow.frame
    local anchor = themed and themed:IsShown() and themed or RXPFrame.CurrentStepFrame or RXPFrame
    local control = _G.ForeverToolsGuideRestedXPMap
    if not control then
        control = CreateFrame("Button", "ForeverToolsGuideRestedXPMap", anchor)
        control:SetSize(20, 20)
        control:SetFrameStrata("MEDIUM")
        control:SetClampedToScreen(true)
        local background = control:CreateTexture(nil, "BACKGROUND")
        background:SetAllPoints()
        background:SetColorTexture(.09, .14, .23, .85)
        local icon = control:CreateTexture(nil, "ARTWORK")
        icon:SetPoint("TOPLEFT", 2, -2)
        icon:SetPoint("BOTTOMRIGHT", -2, 2)
        icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
        icon:SetTexCoord(.08, .92, .08, .92)
        icon:SetVertexColor(.72, .83, .96)
        control:SetScript("OnEnter", function(self)
            icon:SetVertexColor(1, 1, 1)
            if GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText("Показать текущий шаг на карте")
                GameTooltip:Show()
            end
        end)
        control:SetScript("OnLeave", function()
            icon:SetVertexColor(.72, .83, .96)
            if GameTooltip then GameTooltip:Hide() end
        end)
        control:SetScript("OnClick", showRestedXPMap)
    elseif control.anchor == anchor then
        return
    else
        control:SetParent(anchor)
    end
    control.anchor = anchor
    control:ClearAllPoints()
    control:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 4, -1)
end

local function sharedTarget(goal, state)
    local function previous(questID, action, objective)
        local steps = addon.routes[goal.route].steps
        for index = goal.index - 1, 1, -1 do
            local step = steps[index]
            if step.questID == questID and step.action == action and step.objective == objective then return step end
        end
    end
    local _, _, target = describeStep(goal.step, state, previous)
    return target
end

local function makeMinimapButton()
    if not Minimap then return end
    local control = CreateFrame("Button", "ForeverToolsGuideMinimapButton", Minimap)
    control:SetSize(32, 32)
    control:SetFrameStrata("MEDIUM")
    control:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp")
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
        elseif mouseButton == "MiddleButton" then
            toggleDungeonMap()
        else
            toggleRouteMenu()
        end
    end)
    control:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Forever Tools")
        GameTooltip:AddLine("ЛКМ: список маршрутов", 1, 1, 1)
        GameTooltip:AddLine("ПКМ: отойти от маршрута", 1, 1, 1)
        GameTooltip:AddLine("Колесо: карта подземелья", 1, 1, 1)
        GameTooltip:AddLine("Зажмите ЛКМ и перетащите значок", 1, 1, 1)
        GameTooltip:Show()
    end)
    control:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, first, second)
    if event == "PLAYER_LOGIN" then
        loadClassRoutes()
        if type(ForeverToolsGuideDB) ~= "table" then ForeverToolsGuideDB = {} end
        db = ForeverToolsGuideDB
        local key = addon.routes[db.route] and db.route or addon.routeOrder[1]
        if type(db.routes) ~= "table" then
            db.routes = {}
            if key == db.route then
                db.routes[key] = {
                    index = db.index,
                    manual = db.manual == true,
                    visited = db.enabled == true or (type(db.index) == "number" and db.index > 1),
                }
            end
        end
        db.index, db.manual = nil, nil
        for routeKey, saved in pairs(db.routes) do
            local entry = addon.routes[routeKey]
            if entry then migrateRouteProgress(entry, saved) end
        end
        selectRoute(key)
        db.enabled = db.enabled == true and not db.detour
        if not db.enabled and (db.detour or progress.visited) then pauseMessage = "Маршрут на паузе." end
        makeShell()
        makePanel()
        makeRouteMenu()
        makeMinimapButton()
        makeRestedXPMapButton()
        if addon.CreateActivities then
            activities = addon.CreateActivities({
                page = makePage, open = openPage, close = closeWindow, label = label, button = button, api = pathAPI,
                questState = questState, questDone = questDone, sharedTarget = sharedTarget,
                saved = db, pauseGuide = suspendGuide, showRestedXP = setRestedXPShown,
            })
        end
        if db.enabled and not (restedXPVisible() and matchingRestedXPRoute()) then openPage(panel) end
        events:RegisterEvent("QUEST_ACCEPTED")
        events:RegisterEvent("QUEST_TURNED_IN")
        events:RegisterEvent("QUEST_LOG_UPDATE")
        events:RegisterEvent("QUEST_POI_UPDATE")
        events:RegisterEvent("PLAYER_ENTERING_WORLD")
        events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
        events:RegisterEvent("PLAYER_LEVEL_UP")
        events:RegisterEvent("BAG_UPDATE_DELAYED")
        local messages = RXP and LibStub and LibStub("AceEvent-3.0", true)
        if messages then
            local function restedXPChanged(eventName)
                refreshSource = eventName
                queueRefresh()
            end
            messages.RegisterMessage(events, "RXP_STEP_ACTIVATED", restedXPChanged)
            messages.RegisterMessage(events, "RXP_STEP_DEACTIVATED", restedXPChanged)
            messages.RegisterMessage(events, "RXP_GUIDE_LOADED", restedXPChanged)
        end
        local api = pathAPI()
        if api and type(api.Subscribe) == "function" then
            api.Subscribe(function(changes)
                if changes.stop or changes.started or changes.changed or changes.ended or changes.replan then
                    makeRestedXPMapButton()
                    refreshSource = "SPF_change"
                    queueRefresh()
                end
            end)
        end
        refresh()
        if activities then activities.Refresh() end
    else
        if event == "PLAYER_ENTERING_WORLD" then makeRestedXPMapButton() end
        if event == "PLAYER_REGEN_ENABLED" and resumeAfterCombat then resumeRoute(resumeAfterCombat) end
        if event == "QUEST_TURNED_IN" and type(first) == "number" then
            justTurnedIn[first] = true
        elseif event == "QUEST_ACCEPTED" and type(second) == "number" then
            justTurnedIn[second] = nil
        end
        refreshSource = event
        queueRefresh()
    end
end)

SLASH_FOREVERTOOLSDUNGEONMAP1 = "/ftmap"
SlashCmdList.FOREVERTOOLSDUNGEONMAP = function(input)
    if input and input:match("^%s*debug%s*$") then
        addon.PrintDungeonLocation()
        return
    end
    if db then toggleDungeonMap() end
end
SLASH_FOREVERTOOLSGUIDE1 = "/ftguide"
SlashCmdList.FOREVERTOOLSGUIDE = function(input)
    if not db then return end
    local selected = input:match("^route%s+(%S+)$")
    if selected then
        if not addon.routes[selected] then
            print("Forever Tools: неизвестный маршрут. /ftguide list")
            return
        end
        startRoute(selected, "route_command")
    elseif input == "menu" then
        showRouteMenu()
    elseif input == "rxpmap" then
        showRestedXPMap()
    elseif input == "handins" and activities then
        activities.Handins()
    elseif input == "shared" and activities then
        if not restedXP or restedXP.authored then
            activities.Shared(db.route, order[progress.index] or progress.index)
        end
    elseif input == "list" then
        for _, key in ipairs(addon.routeOrder) do
            print(("Forever Tools: %s — %s"):format(key, addon.routes[key].title))
        end
    elseif input == "debug" then
        local step = currentStep()
        local quest = questState(step and step.questID)
        local state = pathState()
        print(("Forever Tools: route=%s step=%d/%d action=%s questID=%s on=%s completed=%s ready=%s enabled=%s manual=%s SPF=%s event=%s"):format(
            db.route, progress.index, #route.steps, step and step.action or "end", tostring(step and step.questID),
            tostring(quest.active), tostring(quest.turnedIn), tostring(quest.ready), tostring(db.enabled),
            tostring(progress.manual), tostring(state and state.owner), refreshSource))
        for index = math.max(1, #transitions - 4), #transitions do
            print("Forever Tools: " .. transitions[index])
        end
    elseif input == "reset" then
        syncRestedXP()
        if restedXP then
            print("Forever Tools: текущий шаг меняется в RestedXP.")
            return
        end
        cancelPlanning()
        clearNavigation()
        db.routes[db.route] = nil
        selectRoute(db.route)
        progress.visited = true
        refreshSource = "reset_command"
        refresh()
    elseif input == "stop" then
        pauseGuide()
    elseif input == "resume" then
        resumeRoute("resume_command")
    else
        togglePanel()
    end
end
