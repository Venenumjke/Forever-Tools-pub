# Forever Tools Guide

Открытый исходный код экспериментального аддона для WoW Forever. Он показывает собственные маршруты сбора и сдачи заданий подземелий 50–60 и передаёт текущую цель в отдельно установленный [Shortest Path Forever](https://github.com/cjber/shortest-path-forever), чтобы тот построил путь с учётом пешего хода, перелётов и транспорта.

В версии `0.5.1` есть 12 маршрутов подземелий 50–60 для Альянса и Тюрьма Алькац. Гид показывает ветки текущего класса и собирает готовые сдачи в одну поездку. Команда `/ftmap` открывает два отдельных плана Храма Атал’Хаккара из Atlas Forever или карту текущего подземелья в Forever Dungeon Routes. Переключение планов по названию помещения проверено в локальном сценарии. Проверка в игре ещё предстоит.

## Установка

1. Скачайте [архив Forever Tools Guide](https://github.com/Venenumjke/Forever-Tools-pub/archive/refs/heads/main.zip) и скопируйте из него папку `ForeverTools_Guide` в `World of Warcraft\_forever_\Interface\AddOns`.
2. Для навигации скачайте архив `ShortestPathForever-v1.50.0-forever.zip` на [странице выпуска Shortest Path Forever](https://github.com/cjber/shortest-path-forever/releases/tag/v1.50.0) и распакуйте его в ту же папку `AddOns`. Проверьте, что в папке каждого аддона сразу лежит его файл `.toc`.
3. Для карт положите в `AddOns` также [Atlas Forever 3.18.6](https://www.curseforge.com/wow/addons/atlas-forever/files/9044541) и [Forever Dungeon Routes 1.3.16](https://github.com/Checkov23/ForeverDungeonRoutes/releases/tag/v1.3.16).
4. После первой установки перезапустите WoW и нажмите значок карты у миникарты. Выберите подземелье и нажмите «Начать» или «Продолжить». Список также открывается командой `/ftguide menu`.

Для синхронизации с RestedXP установите пакеты маршрутов Forever Tools версии 0.3.0 и откройте один из них. Меняйте шаги в RestedXP, оба окна покажут один и тот же шаг. Команды и подсказки перечислены в [инструкции к аддону](ForeverTools_Guide/README.md).

Собственный код аддона распространяется по [GPL-3.0-or-later](LICENSE). Права на внешние компоненты описаны в [THIRD_PARTY.md](THIRD_PARTY.md).
