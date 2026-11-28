# Forever Tools Guide

Открытый исходный код экспериментального аддона для WoW Forever. Он показывает собственные маршруты сбора и сдачи заданий подземелий 50–60 и передаёт текущую цель в отдельно установленный [Shortest Path Forever](https://github.com/cjber/shortest-path-forever), чтобы тот построил путь с учётом пешего хода, перелётов и транспорта.

В версии `0.1.3` есть все 12 тестовых маршрутов подземелий 50–60 для Альянса и задания до входа в Тюрьму Алькац. Путь к шагу 13 Храма Атал'Хаккара проверен в игре. Полное прохождение и виды транспорта ещё нужно проверить. Значок гида можно перетащить вдоль края миникарты.

## Установка

1. Скачайте [архив Forever Tools Guide](https://github.com/Venenumjke/Forever-Tools-pub/archive/refs/heads/main.zip) и скопируйте из него папку `ForeverTools_Guide` в `World of Warcraft\_forever_\Interface\AddOns`.
2. Для навигации скачайте архив `ShortestPathForever-v1.50.0-forever.zip` на [странице выпуска Shortest Path Forever](https://github.com/cjber/shortest-path-forever/releases/tag/v1.50.0) и распакуйте его в ту же папку `AddOns`. Проверьте, что в папке каждого аддона сразу лежит его файл `.toc`. Для Forever Tools Guide достаточно этих двух аддонов.
3. Войдите в игру и выполните `/ftguide list`. Чтобы запустить маршрут, введите его имя, например `/ftguide route SunkenTemple` для Храма Атал'Хаккара.

Если у вас уже установлен RestedXP и вы хотите вести маршрут через Forever Tools, отключите в `/path` опцию `Follow RestedXP guides`. Другие команды перечислены в [инструкции к аддону](ForeverTools_Guide/README.md).

Собственный код аддона распространяется по [GPL-3.0-or-later](LICENSE). Права на внешние компоненты описаны в [THIRD_PARTY.md](THIRD_PARTY.md).
