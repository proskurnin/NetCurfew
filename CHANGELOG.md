# Changelog

Generated from `htdocs/luci-static/resources/netcurfew/releases.json` by `tools/release.py`.

## 1.1.2 — 2026-12-13

- Ready-made packages attached to every GitHub release: .apk for OpenWrt 25.12+, .ipk for 23.05 / 24.10, built with the official OpenWrt SDK (tools/build-packages.sh, GitHub Actions).
- luci-i18n-netcurfew-ru is a separate optional package with the Russian translation.

<details><summary>По-русски</summary>

- К каждому релизу на GitHub прикладываются готовые пакеты: .apk для OpenWrt 25.12+, .ipk для 23.05 / 24.10, собранные официальным OpenWrt SDK (tools/build-packages.sh, GitHub Actions).
- Русский перевод — отдельный необязательный пакет luci-i18n-netcurfew-ru.

</details>

## 1.1.1 — 2026-12-13

- The Turn off / Turn on buttons in the devices table show only an icon (⏻ / ▶); the action is in the tooltip.

<details><summary>По-русски</summary>

- Кнопки «Отключить / Включить» в таблице устройств — только иконка (⏻ / ▶), действие подписано во всплывающей подсказке.

</details>

## 1.1.0 — 2026-12-13

- Turn off / Turn on button for each device in the Devices table: the device has no internet until you turn it back on. A pause does not lift it. Not offered for repeater uplinks.
- New status filter "Turned off manually"; the banner lists manually turned off devices.
- The version is shown next to On/Off; click it to see these release notes.
- Command line: netcurfew block <mac>, netcurfew unblock <mac>, netcurfew version.

<details><summary>По-русски</summary>

- Кнопка «Отключить / Включить» у каждого устройства в таблице «Устройства»: устройство остаётся без интернета, пока его не включат обратно. Пауза это не снимает. Для каналов репитера кнопки нет.
- Новый фильтр статуса «Отключено вручную»; над таблицей перечислены отключённые вручную устройства.
- Рядом с On/Off показывается версия; по клику открываются эти заметки о выпуске.
- Командная строка: netcurfew block <mac>, netcurfew unblock <mac>, netcurfew version.

</details>

## 1.0.0 — 2026-12-13

- First public release.
- Device groups with icons; devices discovered from DHCP leases, Wi-Fi association lists and the ARP table, with vendor lookup by MAC.
- Several schedules per group: block inside or outside a time window, days of the week, date range, presence of another device.
- Unassigned devices have no internet (can be switched to blacklist mode).
- Pause for 30 min / 1 h / 2 h or any number of minutes, with a countdown.
- Compact devices table: sorting, search and filters, label and group saved instantly.
- Rules in nftables at prerouting, priority raw - 10: works ahead of transparent proxies; clients behind MAC-translating repeaters are handled.
- English and Russian UI, one-line installer.

<details><summary>По-русски</summary>

- Первый публичный выпуск.
- Группы устройств с иконками; устройства находятся по DHCP, спискам Wi-Fi-клиентов и ARP, производитель определяется по MAC.
- Несколько расписаний на группу: без интернета внутри или вне окна, дни недели, период дат, присутствие другого устройства.
- Неразобранные устройства без интернета (можно переключить на режим чёрного списка).
- Пауза на 30 мин / 1 ч / 2 ч или своё число минут, с обратным отсчётом.
- Компактная таблица устройств: сортировка, поиск и фильтры, подпись и группа сохраняются сразу.
- Правила nftables в prerouting с приоритетом raw - 10: работают раньше прозрачных прокси; учтены клиенты за репитерами с подменой MAC.
- Интерфейс на английском и русском, установка одной командой.

</details>
