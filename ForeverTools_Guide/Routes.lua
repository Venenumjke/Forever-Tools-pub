-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Venenumjke
local _, addon = ...
local maps = addon.mapIDs

-- Координаты первого пробного маршрута взяты из уже работающего пакета
-- ForeverTools_Alcaz. Отдельные шаги и время поездок ещё нужно проверить в игре.
-- Shortest Path Forever принимает uiMapID и координаты в диапазоне 0–1.
addon.routes = addon.routes or {}
addon.routeOrder = addon.routeOrder or {}
addon.routeOrder[#addon.routeOrder + 1] = "alcaz"
addon.routes.alcaz = {
        title = "Тюрьма Алькац: задания до входа",
        faction = "Alliance",
        minLevel = 48,
        steps = {
            { action = "accept", questID = 96772, map = maps["Alterac Mountains"], x = .156, y = .736,
              title = "Дневник дракона", note = "Возьмите задание у Лан'далока в Даларане." },
            { action = "accept", questID = 95194, map = maps["Stormwind City"], x = .783, y = .708,
              title = "Контакт в Тераморе", note = "Возьмите задание у Матиаса Шоу в Штормграде." },
            { action = "turnin", questID = 95194, map = maps["Dustwallow Marsh"], x = .662, y = .451,
              title = "Контакт в Тераморе", note = "Сдайте задание Салли Маклири в таверне Терамора." },
            { action = "accept", questID = 95196, map = maps["Dustwallow Marsh"], x = .662, y = .451,
              title = "Следи за собой", note = "Возьмите следующее задание у Салли." },
            { action = "turnin", questID = 95196, map = maps["Dustwallow Marsh"], x = .634, y = .424,
              title = "Следи за собой", note = "Салли переместится к кладбищу за городом." },
            { action = "accept", questID = 95198, map = maps["Dustwallow Marsh"], x = .634, y = .424,
              title = "Возвращение короля?", note = "Возьмите задание у Салли." },
            { action = "complete", questID = 95198, map = maps["Dustwallow Marsh"], x = .6627, y = .4904,
              title = "Возвращение короля?", note = "Используйте маскировку в башне и подслушайте разговор. Не подходите близко к Джайне." },
            { action = "turnin", questID = 95198, map = maps["Dustwallow Marsh"], x = .634, y = .424,
              title = "Возвращение короля?", note = "Вернитесь к Салли у кладбища." },
            { action = "accept", questID = 96381, map = maps["Dustwallow Marsh"], x = .634, y = .424,
              title = "Мокрое дело", note = "Возьмите первое задание для подземелья." },
            { action = "accept", questID = 95262, map = maps["Dustwallow Marsh"], x = .634, y = .424,
              title = "Тайная тюрьма", note = "Перед входом проверьте в журнале также «Дневник дракона» и «Мокрое дело»." },
        },
}
