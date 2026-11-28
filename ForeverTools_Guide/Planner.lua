-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...

-- The caller has already checked that every step in the group is independent.
-- Combine actions at the exact same waypoint, keeping their original order.
function addon.PlanVisits(api, steps, indices, finish, onDone)
    local stops = {}
    for _, index in ipairs(indices) do
        local point = steps[index]
        local existing
        for _, stop in ipairs(stops) do
            if addon.SamePlace(stop.point, point) then
                existing = stop
                break
            end
        end
        if not existing then
            existing = { point = point, indices = {} }
            stops[#stops + 1] = existing
        end
        existing.indices[#existing.indices + 1] = index
    end
    local count = #stops
    if count < 2 or count > 4 then return end

    local fromPlayer, toFinish, between = {}, {}, {}
    local requests = {}
    local function addRequest(costs, key, from, to)
        if addon.SamePlace(from, to) then
            costs[key] = 0
        else
            requests[#requests + 1] = function()
                local cost = api.Estimate(from.map, from.x, from.y, to.map, to.x, to.y)
                if type(cost) == "number" and cost >= 0 and cost < math.huge then
                    costs[key] = cost
                    return true
                end
                return false
            end
        end
    end

    for i, stop in ipairs(stops) do
        addRequest(fromPlayer, i, { map = "player" }, stop.point)
    end
    for i, stop in ipairs(stops) do
        between[i] = {}
        if finish then
            addRequest(toFinish, i, stop.point, finish)
        else
            toFinish[i] = 0
        end
        for j, other in ipairs(stops) do
            if i ~= j then addRequest(between[i], j, stop.point, other.point) end
        end
    end

    local function bestOrder()
        local bestCost, best = math.huge
        local path, used = {}, {}
        local function visit(previous, cost)
            if #path == count then
                local total = cost + toFinish[previous]
                if total + 1 < bestCost then
                    bestCost = total
                    best = {}
                    for _, index in ipairs(path) do
                        for _, stepIndex in ipairs(stops[index].indices) do
                            best[#best + 1] = stepIndex
                        end
                    end
                end
                return
            end
            local costs = previous and between[previous] or fromPlayer
            for i = 1, count do
                if not used[i] then
                    used[i] = true
                    path[#path + 1] = i
                    visit(i, cost + costs[i])
                    path[#path] = nil
                    used[i] = nil
                end
            end
        end
        visit(nil, 0)
        return best
    end

    local cancelled = false
    local nextRequest = 1
    local function tick()
        if cancelled then return end
        if not requests[nextRequest]() then
            onDone()
            return
        end
        nextRequest = nextRequest + 1
        if nextRequest > #requests then
            onDone(bestOrder())
        else
            C_Timer.After(0, tick)
        end
    end
    C_Timer.After(0, tick)
    return function() cancelled = true end
end
