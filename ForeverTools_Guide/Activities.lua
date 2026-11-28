-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...

local HANDINS = "ForeverTools_Guide_Handins"
local SHARED = "ForeverTools_Guide_Shared"

local function outdoors()
    return not IsInInstance or not IsInInstance()
end

local function indexHandins()
    local visits, byQuest, ambiguous, exterior = {}, {}, {}, {}
    for _, map in pairs(addon.mapIDs) do exterior[map] = true end
    for _, key in ipairs(addon.routeOrder) do
        local route = addon.routes[key]
        for _, step in ipairs(route.steps) do
            if step.action == "turnin" and exterior[step.map] then
                local prior = byQuest[step.questID]
                if not prior then
                    byQuest[step.questID] = step
                    visits[#visits + 1] = { step = step, faction = route.faction }
                elseif not addon.SamePlace(prior, step) then
                    ambiguous[step.questID] = true
                end
            end
        end
    end
    local result = {}
    for _, visit in ipairs(visits) do
        if not ambiguous[visit.step.questID] then result[#result + 1] = visit end
    end
    return result
end

local function estimateFromPlayer(api, point)
    return api.Estimate("player", nil, nil, point.map, point.x, point.y)
end

-- All points enter the comparison. With more than four stops, compare
-- the next leg again after each visit instead of searching permutations.
local function chooseHandin(api, steps, callback)
    local unique = {}
    for _, step in ipairs(steps) do
        local found = false
        for _, point in ipairs(unique) do
            if addon.SamePlace(step, point) then found = true break end
        end
        if not found then unique[#unique + 1] = step end
    end
    if not api or api.version ~= 2 or (api.minor or 0) < 13 or not api.Estimate or #unique == 1 then
        return
    end
    if #unique <= 4 and addon.PlanVisits then
        local indices = {}
        for index = 1, #unique do indices[index] = index end
        return addon.PlanVisits(api, unique, indices, nil, function(order)
            callback(order and unique[order[1]] or unique[1])
        end)
    end
    local cancelled, index, best, time = false, 1, unique[1], math.huge
    local function tick()
        if cancelled then return end
        local step = unique[index]
        local cost = estimateFromPlayer(api, step)
        if type(cost) == "number" and cost >= 0 and cost < time then best, time = step, cost end
        index = index + 1
        if index <= #unique then C_Timer.After(0, tick) else callback(best) end
    end
    C_Timer.After(0, tick)
    return function() cancelled = true end
end

local function readiness(step, state)
    if state.turnedIn then return "сдано", "D", 0, 0 end
    if not state.active then return "ещё не взято", "N", 0, 0 end
    if state.ready then return "готово к сдаче", "R", 0, 0 end
    local objective = state.objectives and state.objectives[step.objective or state.firstUnfinished or 1]
    if objective then
        local done = tonumber(objective.numFulfilled) or 0
        local total = tonumber(objective.numRequired) or 0
        if total > 0 then return ("%d/%d"):format(done, total), "P", done, total end
    end
    return "в работе", "P", 0, 0
end

local statusNames = { D = "сдано", N = "ещё не взято", R = "готово к сдаче", P = "в работе" }
local stageCode = { accept = "A", complete = "C", turnin = "T" }

local function goalCode(goal, state)
    local _, status, done, total = readiness(goal.step, state)
    local entry = addon.routes[goal.route]
    local index = entry.toShared and entry.toShared[goal.index] or goal.index
    return ("FTG1:%s:%d:%d:%s:%s:%d:%d"):format(
        goal.route, index, goal.step.questID, stageCode[goal.step.action], status, done, total)
end

local function decodeGoal(value)
    if #value > 130 then return end
    local route, index, quest, stage, status, done, total =
        value:match("^%s*FTG1:(%w+):(%d+):(%d+):([ACT]):([DNRP]):(%d+):(%d+)%s*$")
    local entry = route and addon.routes[route]
    index = tonumber(index)
    if entry and entry.fromShared then index = entry.fromShared[index] end
    local step = entry and entry.steps[index]
    if not step or step.questID ~= tonumber(quest) or stageCode[step.action] ~= stage then return end
    done, total = tonumber(done), tonumber(total)
    if total > 100000 or done > total then return end
    local progress = statusNames[status]
    if status == "P" and total > 0 then progress = ("%d/%d"):format(done, total) end
    return { route = route, index = index, step = step }, progress
end

function addon.CreateActivities(ui)
    local index = indexHandins()
    local handins = ui.window("ForeverToolsGuideHandins", 248)
    local shared = ui.window("ForeverToolsGuideShared", 248)
    local activeOwner, point, cancelPlan
    local goal, localGoal, peerProgress
    local refreshHandins

    local function stop(owner)
        if owner and owner ~= activeOwner then return end
        if cancelPlan then cancelPlan() end
        local api = ui.api()
        if activeOwner and api and api.Cancel then api.Cancel(activeOwner) end
        activeOwner, point, cancelPlan = nil, nil, nil
    end

    local function ready()
        local steps = {}
        if not outdoors() then return steps end
        local faction = UnitFactionGroup("player")
        for _, visit in ipairs(index) do
            if visit.faction == faction then
                local state = ui.questState(visit.step.questID)
                if state.active and state.ready and not state.turnedIn then steps[#steps + 1] = visit.step end
            end
        end
        return steps
    end

    local function navigate(owner, target, title, kind)
        local api = ui.api()
        if not api then return false end
        if api.version == 2 and (api.minor or 0) >= 13 and type(api.NavigateRoute) == "function" then
            return api.NavigateRoute(owner, {{ map = target.map, x = target.x, y = target.y,
                title = title, kind = kind, hold = true }})
        end
        return api.Navigate(owner, target.map, target.x, target.y, title, kind)
    end

    local function otherJourney(owner)
        local api = ui.api()
        local state = api and api.JourneyState and api.JourneyState()
        return state and (state.busy or state.owner) and state.owner ~= owner
    end

    local function handinStop(target)
        if activeOwner ~= HANDINS then return end
        cancelPlan = nil
        if otherJourney(HANDINS) then
            stop(HANDINS)
            handins.status:SetText("Поездка на паузе. Другой маршрут занял навигацию.")
            return
        end
        local activeTarget
        for _, step in ipairs(ready()) do
            if addon.SamePlace(step, target) then activeTarget = step break end
        end
        if not activeTarget then
            refreshHandins()
            return
        end
        target = activeTarget
        if navigate(HANDINS, target, "Сдать: " .. target.title, "turnin") then
            point = target
            handins.status:SetText("Следующая остановка · " .. target.title)
            refreshHandins()
        else
            stop(HANDINS)
            handins.status:SetText("Путь пока недоступен. Попробуйте начать снова после боя.")
        end
    end

    refreshHandins = function(force)
        if not handins:IsShown() and activeOwner ~= HANDINS then return end
        local steps = ready()
        handins.start:SetEnabled(#steps > 0)
        handins.stop:SetEnabled(activeOwner == HANDINS)
        local names, atStop = {}, {}
        local stopCount = 0
        for _, step in ipairs(steps) do
            if #names < 5 then names[#names + 1] = step.title end
            if addon.SamePlace(step, point) then
                stopCount = stopCount + 1
                if #atStop < 4 then atStop[#atStop + 1] = step.title end
            end
        end
        local total = #steps > 0 and ("Готовы к сдаче · %d"):format(#steps) or "Готовых сдач с известной точкой сейчас нет."
        handins.summary:SetText(outdoors() and total or "Выйдите из подземелья, чтобы собрать сдачи в поездку.")
        if #atStop > 0 then
            if stopCount > #atStop then atStop[#atStop + 1] = ("Ещё %d"):format(stopCount - #atStop) end
            handins.list:SetText("На этой остановке\n" .. table.concat(atStop, "\n"))
        else
            if #steps > #names then names[#names + 1] = ("Ещё %d"):format(#steps - #names) end
            handins.list:SetText(table.concat(names, "\n"))
        end
        if activeOwner ~= HANDINS then return end
        if #steps == 0 then
            stop(HANDINS)
            handins.status:SetText(outdoors() and "Поездка завершена." or "Поездка приостановлена в подземелье.")
        elseif not force and otherJourney(HANDINS) then
            stop(HANDINS)
            handins.status:SetText("Поездка на паузе. Другой маршрут занял навигацию.")
        elseif #atStop == 0 and not cancelPlan then
            local api = ui.api()
            if force and otherJourney(HANDINS) then
                if navigate(HANDINS, steps[1], "Сдать: " .. steps[1].title, "turnin") then
                    point = steps[1]
                    handins.status:SetText("Следующая остановка · " .. point.title)
                else
                    stop(HANDINS)
                    handins.status:SetText("Путь пока недоступен.")
                end
            else
                cancelPlan = chooseHandin(api, steps, handinStop)
                if cancelPlan then
                    handins.status:SetText("Сравниваем время до готовых сдач…")
                else
                    handinStop(steps[1])
                end
            end
        end
        handins.stop:SetEnabled(activeOwner == HANDINS)
    end

    local function setSharedText()
        local state = goal and ui.questState(goal.step.questID)
        shared.heading:SetText(goal and goal.step.title or "Выберите квест в гиде или вставьте код друга.")
        shared.ours:SetText(goal and ("У тебя · " .. readiness(goal.step, state)) or "")
        shared.peer:SetText(peerProgress and ("У друга · " .. peerProgress) or "Вставьте код друга, чтобы увидеть его прогресс.")
        shared.copy:SetEnabled(goal ~= nil)
        shared.start:SetEnabled(goal ~= nil)
        shared.current:SetEnabled(localGoal ~= nil)
        return state
    end

    local function refreshShared(force)
        if not shared:IsShown() and activeOwner ~= SHARED then return end
        local state = setSharedText()
        if activeOwner ~= SHARED or not goal then return end
        local step = goal.step
        if not force and otherJourney(SHARED) then
            stop(SHARED)
            shared.status:SetText("Общая цель сохранена. Другой маршрут занял навигацию.")
        elseif ui.questDone(step, state) then
            stop(SHARED)
            shared.status:SetText("Твой шаг готов. Общая цель остаётся в этом окне.")
        else
            local target = ui.sharedTarget(goal, state)
            if not target or not target.map then
                stop(SHARED)
                shared.status:SetText("Для твоей стадии пока нет точки на карте. Проверь журнал.")
            elseif force or not addon.SamePlace(target, point) then
                local action = target.action or step.action
                local kind = action == "accept" and "pickup" or (action == "turnin" and "turnin" or "objective")
                if navigate(SHARED, target, "Общая цель · " .. step.title, kind) then
                    point = target
                    shared.status:SetText("Путь построен к твоей стадии общей цели.")
                else
                    stop(SHARED)
                    shared.status:SetText("Путь пока недоступен.")
                end
            end
        end
    end

    ui.label(handins, "GameFontNormalLarge", 500, 18, -17):SetText("Поездка по готовым сдачам")
    handins.summary = ui.label(handins, "GameFontNormal", 524, 18, -46)
    handins.list = ui.label(handins, "GameFontHighlight", 524, 18, -73)
    handins.status = ui.label(handins, "GameFontHighlightSmall", 524, 18, -172)
    handins.start = ui.button(handins, "Поехать", 110, "BOTTOMLEFT", 18, 18, function()
        stop()
        ui.pauseGuide()
        activeOwner = HANDINS
        refreshHandins(true)
    end)
    handins.stop = ui.button(handins, "Остановить", 110, "BOTTOMLEFT", 136, 18, function()
        stop(HANDINS)
        handins.status:SetText("Поездка на паузе.")
        refreshHandins()
    end)
    ui.button(handins, "Закрыть", 100, "BOTTOMRIGHT", -18, 18, function() handins:Hide() end)

    ui.label(shared, "GameFontNormalLarge", 500, 18, -17):SetText("Общая цель")
    shared.heading = ui.label(shared, "GameFontNormal", 524, 18, -47)
    shared.ours = ui.label(shared, "GameFontHighlight", 252, 18, -73)
    shared.peer = ui.label(shared, "GameFontHighlight", 260, 280, -73)
    shared.status = ui.label(shared, "GameFontHighlightSmall", 524, 18, -155)
    local code = CreateFrame("EditBox", nil, shared, "InputBoxTemplate")
    code:SetAutoFocus(false)
    code:SetSize(508, 24)
    code:SetPoint("TOPLEFT", 24, -113)
    code:SetMaxLetters(130)
    code:SetScript("OnEscapePressed", code.ClearFocus)
    shared.copy = ui.button(shared, "Мой код", 100, "BOTTOMLEFT", 18, 18, function()
        code:SetText(goalCode(goal, ui.questState(goal.step.questID)))
        code:SetFocus()
        code:HighlightText()
        shared.status:SetText("Скопируйте код и отправьте его другу.")
    end)
    shared.import = ui.button(shared, "Принять код", 110, "BOTTOMLEFT", 126, 18, function()
        local imported, progress = decodeGoal(code:GetText())
        if not imported then
            shared.status:SetText("Код не распознан. Сверьте версии гида и скопируйте его целиком.")
            return
        end
        local sameGoal = goal and imported.route == goal.route and imported.index == goal.index
        if not sameGoal then stop(SHARED) end
        goal, peerProgress = imported, progress
        code:ClearFocus()
        setSharedText()
        if sameGoal then
            shared.status:SetText("Прогресс друга обновлён.")
        else
            shared.status:SetText("Цель принята. Нажмите «Вести», чтобы построить путь.")
        end
    end)
    shared.start = ui.button(shared, "Вести", 100, "BOTTOMLEFT", 244, 18, function()
        stop()
        ui.pauseGuide()
        activeOwner = SHARED
        refreshShared(true)
    end)
    shared.current = ui.button(shared, "Текущий шаг гида", 148, "TOPRIGHT", -18, -12, function()
        if not localGoal then return end
        stop(SHARED)
        goal, peerProgress = localGoal, nil
        code:SetText("")
        setSharedText()
        shared.status:SetText("Нажмите «Мой код», чтобы поделиться этим шагом.")
    end)
    ui.button(shared, "Закрыть", 100, "BOTTOMRIGHT", -18, 18, function() shared:Hide() end)

    return {
        Handins = function()
            shared:Hide()
            handins:Show()
            refreshHandins()
        end,
        Shared = function(route, stepIndex)
            handins:Hide()
            local entry = addon.routes[route]
            local step = entry and entry.steps[stepIndex]
            localGoal = step and stageCode[step.action] and { route = route, index = stepIndex, step = step } or nil
            if not goal then
                goal = localGoal
            end
            shared:Show()
            refreshShared()
        end,
        ReadyCount = function() return #ready() end,
        Stop = function()
            stop()
            handins:Hide()
            shared:Hide()
        end,
        Refresh = function()
            refreshHandins()
            refreshShared()
        end,
    }
end
