-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...

local HANDINS = "ForeverTools_Guide_Handins"
local SHARED = "ForeverTools_Guide_Shared"
local RESTED_GROUP, RESTED_PREFIX = "Forever Tools", "Hand-ins "

local function canUseRestedXP()
    return RXP and RXPGuides and type(RXPGuides.RegisterGuide) == "function" and
        type(RXP.LoadGuideTable) == "function" and type(RXP.GetGuideTable) == "function"
end

local function isRestedHandin(guide)
    return guide and guide.group == RESTED_GROUP and type(guide.name) == "string" and
        guide.name:sub(1, #RESTED_PREFIX) == RESTED_PREFIX
end

local function registerHandinGuide(steps)
    local ids = {}
    for _, step in ipairs(steps) do ids[#ids + 1] = step.questID end
    if #ids == 0 then return end
    local name = RESTED_PREFIX .. table.concat(ids, "-")
    if RXP.GetGuideTable(RESTED_GROUP, name) then return name end
    local lines = {"#forever", "#group " .. RESTED_GROUP, "#name " .. name, "#displayname Готовые сдачи", "#version 1"}
    for _, step in ipairs(steps) do
        lines[#lines + 1] = ("\nstep\n    .goto %d,%.4f,%.4f\n    >>Сдайте «%s».\n    .isOnQuest %d\n    .turnin %d"):format(
            step.map, step.x * 100, step.y * 100, step.title, step.questID, step.questID)
    end
    local ok = pcall(RXPGuides.RegisterGuide, table.concat(lines, "\n") .. "\n")
    if ok and RXP.GetGuideTable(RESTED_GROUP, name) then return name end
end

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

local function planRestedHandins(api, steps, callback)
    local groups, indices = {}, {}
    for index, step in ipairs(steps) do
        indices[index] = index
        local group
        for _, candidate in ipairs(groups) do
            if addon.SamePlace(candidate.point, step) then group = candidate break end
        end
        if not group then
            group = {point = step, steps = {}}
            groups[#groups + 1] = group
        end
        group.steps[#group.steps + 1] = step
    end
    local function orderedSteps(order)
        local result = {}
        for _, index in ipairs(order or indices) do result[#result + 1] = steps[index] end
        callback(result)
    end
    if #groups <= 1 or not api or not api.Estimate then
        orderedSteps()
        return
    end
    if #groups <= 4 then
        return addon.PlanVisits(api, steps, indices, nil, orderedSteps)
    end

    local stopped, from = false, {map = "player"}
    local order, cursor, best, shortest = {}, 1, 1, math.huge
    local function tick()
        if stopped then return end
        local to = groups[cursor].point
        local cost = api.Estimate(from.map, from.x, from.y, to.map, to.x, to.y)
        if type(cost) == "number" and cost >= 0 and cost < shortest then best, shortest = cursor, cost end
        cursor = cursor + 1
        if cursor > #groups then
            local group = table.remove(groups, best)
            for _, step in ipairs(group.steps) do order[#order + 1] = step end
            from, cursor, best, shortest = group.point, 1, 1, math.huge
        end
        if #groups == 0 then callback(order) else C_Timer.After(0, tick) end
    end
    C_Timer.After(0, tick)
    return function() stopped = true end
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
    local handins = ui.page("ForeverToolsGuideHandins", 248, "Forever Tools / Готовые сдачи")
    local shared = ui.page("ForeverToolsGuideShared", 248, "Forever Tools / Общая цель")
    local activeOwner, point, cancelPlan
    local restedHandin, sentQuests
    local goal, localGoal, peerProgress
    local refreshHandins

    local function restoreRestedHandin(allowEmpty)
        local previous = ui.saved.handinReturn
        if type(previous) ~= "table" or not canUseRestedXP() or (InCombatLockdown and InCombatLockdown()) then return end
        local current = RXP.currentGuide
        if not isRestedHandin(current) and not (allowEmpty and (not current or current.empty)) then
            ui.saved.handinReturn = nil
            return
        end
        if type(previous.group) == "string" and type(previous.name) == "string" then
            if not RXP.GetGuideTable(previous.group, previous.name) then return end
            pcall(RXP.LoadGuideTable, RXP, previous.group, previous.name)
        elseif RXP.emptyGuide and type(RXP.LoadGuide) == "function" then
            pcall(RXP.LoadGuide, RXP, RXP.emptyGuide)
        end
        ui.saved.handinReturn = nil
        if type(previous.shown) == "boolean" then ui.showRestedXP(previous.shown) end
    end

    local function stop(owner)
        if owner and owner ~= activeOwner then return end
        if cancelPlan then cancelPlan() end
        local api = ui.api()
        if activeOwner and api and api.Cancel then api.Cancel(activeOwner) end
        if restedHandin or isRestedHandin(RXP and RXP.currentGuide) then restoreRestedHandin(false) end
        activeOwner, point, cancelPlan = nil, nil, nil
        restedHandin, sentQuests = nil, nil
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

    local function startRestedHandins()
        if InCombatLockdown and InCombatLockdown() then
            stop(HANDINS)
            handins.status:SetText("Откройте поездку в RestedXP после боя.")
            return
        end
        handins.status:SetText("Подбираем порядок сдач для RestedXP…")
        handins.stop:SetEnabled(true)
        restedHandin = true
        cancelPlan = planRestedHandins(ui.api(), ready(), function(order)
            if activeOwner ~= HANDINS or restedHandin ~= true then return end
            cancelPlan = nil
            local steps, stillReady = {}, {}
            for _, step in ipairs(ready()) do stillReady[step.questID] = true end
            for _, step in ipairs(order) do
                if stillReady[step.questID] then steps[#steps + 1] = step end
            end
            if (InCombatLockdown and InCombatLockdown()) or not canUseRestedXP() then
                stop(HANDINS)
                handins.status:SetText("Повторите запуск в RestedXP после боя.")
                return
            end
            local name = registerHandinGuide(steps)
            if name then
                local previous = RXP.currentGuide
                if previous and previous.empty then previous = nil end
                local shown = RXP.settings and RXP.settings.profile and RXP.settings.profile.showEnabled
                ui.saved.handinReturn = {group = previous and previous.group, name = previous and previous.name, shown = shown}
                local ok = pcall(RXP.LoadGuideTable, RXP, RESTED_GROUP, name)
                if ok and isRestedHandin(RXP.currentGuide) and RXP.currentGuide.name == name then
                    if type(RXP.SetStep) == "function" then pcall(RXP.SetStep, 1) end
                    ui.showRestedXP(true)
                    sentQuests = {}
                    for _, step in ipairs(steps) do sentQuests[step.questID] = true end
                    restedHandin = name
                    handins.status:SetText("Маршрут готовых сдач открыт в RestedXP.")
                    ui.close()
                    return
                end
            end
            restoreRestedHandin(true)
            stop(HANDINS)
            handins.status:SetText("RestedXP не открыл маршрут готовых сдач.")
        end)
    end

    refreshHandins = function(force)
        if not handins:IsShown() and activeOwner ~= HANDINS then return end
        local steps = ready()
        handins.start:SetText(canUseRestedXP() and "Открыть в RestedXP" or "Поехать")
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
        if restedHandin then
            if restedHandin == true then return end
            local pending = false
            for questID in pairs(sentQuests) do
                local state = ui.questState(questID)
                if state.active and not state.turnedIn then pending = true break end
            end
            local current = RXP and RXP.currentGuide
            if not pending or not isRestedHandin(current) or current.name ~= restedHandin then
                if not pending then restoreRestedHandin(true) else ui.saved.handinReturn = nil end
                stop(HANDINS)
                handins.status:SetText(pending and "В RestedXP выбран другой маршрут." or "Поездка по сдачам завершена.")
                handins.stop:SetEnabled(false)
            end
            return
        end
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

    handins.summary = ui.label(handins, "GameFontNormalLarge", 610, 18, -18)
    handins.list = ui.label(handins, "GameFontHighlight", 610, 18, -55)
    handins.status = ui.label(handins, "GameFontHighlightSmall", 610, 18, -174)
    handins.start = ui.button(handins, "Поехать", 164, "BOTTOMLEFT", 18, 18, function()
        stop()
        ui.pauseGuide()
        activeOwner = HANDINS
        if canUseRestedXP() then startRestedHandins() else refreshHandins(true) end
    end, true)
    handins.stop = ui.button(handins, "Остановить", 110, "BOTTOMLEFT", 192, 18, function()
        stop(HANDINS)
        handins.status:SetText("Поездка на паузе.")
        refreshHandins()
    end)
    shared.heading = ui.label(shared, "GameFontNormalLarge", 434, 18, -17)
    shared.ours = ui.label(shared, "GameFontHighlight", 290, 18, -62)
    shared.peer = ui.label(shared, "GameFontHighlight", 300, 325, -62)
    shared.status = ui.label(shared, "GameFontHighlightSmall", 610, 18, -146)
    local code = CreateFrame("EditBox", nil, shared, "InputBoxTemplate")
    code:SetAutoFocus(false)
    code:SetSize(599, 24)
    code:SetPoint("TOPLEFT", 24, -106)
    code:SetMaxLetters(130)
    code:SetScript("OnEscapePressed", code.ClearFocus)
    shared:SetScript("OnHide", function() code:ClearFocus() end)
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
    end, true)
    shared.current = ui.button(shared, "Текущий шаг гида", 148, "TOPRIGHT", -18, -12, function()
        if not localGoal then return end
        stop(SHARED)
        goal, peerProgress = localGoal, nil
        code:SetText("")
        setSharedText()
        shared.status:SetText("Нажмите «Мой код», чтобы поделиться этим шагом.")
    end)
    return {
        Handins = function()
            ui.open(handins)
            refreshHandins()
        end,
        Shared = function(route, stepIndex)
            local entry = addon.routes[route]
            local step = entry and entry.steps[stepIndex]
            localGoal = step and stageCode[step.action] and { route = route, index = stepIndex, step = step } or nil
            if not goal then
                goal = localGoal
            end
            ui.open(shared)
            refreshShared()
        end,
        ReadyCount = function() return #ready() end,
        Stop = function()
            stop()
        end,
        Refresh = function()
            if ui.saved.handinReturn and not restedHandin then restoreRestedHandin(true) end
            refreshHandins()
            refreshShared()
        end,
    }
end
