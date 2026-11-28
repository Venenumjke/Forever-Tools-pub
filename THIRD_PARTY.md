# Внешние аддоны и права

Собственный `ForeverTools_Guide` распространяется по [GPL-3.0-or-later](LICENSE). Ниже перечислены отдельные компоненты, исходники которых в этот репозиторий не включены.

- [Shortest Path Forever](https://github.com/cjber/shortest-path-forever) устанавливается отдельно и предоставляет [публичный API](https://github.com/cjber/shortest-path-forever/blob/main/docs/api.md). Его исходники и карты распространяются по [GPLv3](https://github.com/cjber/shortest-path-forever/blob/main/LICENSE); в этом репозитории их нет.
- [RestedXP / RXPGuides](https://github.com/RestedXP/RXPGuides) — необязательная зависимость для синхронизации собственных маршрутов Forever Tools. Интеграция читает текущий шаг из установленного аддона. Код и маршруты RestedXP распространяются отдельно по своим условиям. [Лицензия исходного кода RXPGuides](https://github.com/RestedXP/RXPGuides/blob/main/LICENSE).
- ID заданий и карт, координаты и названия — справочные игровые факты, собранные для собственных маршрутов. В игре подтверждён один шаг маршрута Храма Атал'Хаккара и передача его точки Shortest Path; остальные игровые данные требуют проверки на актуальной версии WoW Forever.
- [OpenMap](https://github.com/openmap-world/openmap) — необязательный источник поэтажных карт. Forever Tools читает ссылки и подписи из отдельно установленного пакета. Плитки отображаются клиентом. Исходники OpenMap, карты и текстуры распространяются отдельно по своим условиям.
