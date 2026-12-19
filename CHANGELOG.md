# Changelog

Generated from `htdocs/luci-static/resources/netcurfew/releases.json` by `tools/release.py`.

## 1.4.2 — 2026-12-19

- Fix: a device behind a repeater could get no internet after the router gave it the IP that a blocked device used before. The blocked device, now offline, kept its old IP in the rules and blocked the new holder of that IP. The current holder of an IP (online, or holding the DHCP lease) now owns it; an old record no longer blocks anyone.

<details><summary>По-русски</summary>

- Исправлено: устройство за репитером могло остаться без интернета, если роутер выдал ему IP, которым раньше пользовалось заблокированное устройство. Заблокированное устройство было уже офлайн, но его старый IP оставался в правилах и блокировал нового владельца адреса. Теперь IP принадлежит тому, кто им пользуется сейчас (онлайн или с действующей арендой DHCP); старая запись больше никого не блокирует.

</details>

## 1.4.1 — 2026-12-19

- Fix: a device behind a dual-band repeater could lose the internet for up to 10 minutes. Such a repeater forwards a client with either of its two relay MACs and may switch between them at any moment; NetCurfew now accepts the client with every relay MAC of the repeater (and blocks it with every one), instead of only the MAC seen at the last scan.

<details><summary>По-русски</summary>

- Исправлено: устройство за двухдиапазонным репитером могло терять интернет до 10 минут. Такой репитер пересылает трафик клиента то с одного, то с другого своего MAC (при смене диапазона связи с роутером). Теперь NetCurfew узнаёт клиента с любым MAC репитера (и блокирует тоже с любым), а не только с тем, что был при последнем сканировании.

</details>

## 1.4.0 — 2026-12-14

- Light on the router. When nothing is restricted there are no firewall rules at all. When something is, a device with internet costs one set lookup per packet: the forwarding speed stays as without NetCurfew.
- Statistics and daily limits are now optional and off by default (Settings → Statistics and daily limits). Counting traffic costs a little speed, so turn them on only if you need them. After the upgrade they are off unless they were set on explicitly.
- The minute check runs in memory and starts no processes. nft runs only when the rules change. Devices are looked up every 10 minutes and on every DHCP lease (every minute with statistics or a presence condition).
- A device the router has never seen is stopped on its first connection, before any scan.
- Flash is written every 6 hours at most (was hourly), plus when a new device appears and on stop.
- Open LuCI pages only read the state. They no longer rebuild the rules every few seconds.
- Flow offloading: no more warning or "turn it off" button. Keep it on, it saves CPU and speed; NetCurfew still cuts the open connections of a device that loses access.
- The rules moved to prerouting priority mangle - 10: after connection tracking, still before tproxy and redirect.

<details><summary>По-русски</summary>

- Лёгкий для роутера. Когда ничего не ограничено, правил в файрволе нет совсем. Когда ограничено, устройство с интернетом стоит одной проверки по таблице на пакет: скорость такая же, как без NetCurfew.
- Статистика и дневные лимиты теперь необязательны и по умолчанию выключены (Настройки → «Статистика и дневные лимиты»). Подсчёт трафика немного снижает скорость, включайте, только если нужно. После обновления они выключены, если не были включены явно.
- Ежеминутная проверка идёт в памяти и не запускает программ. nft вызывается, только когда правила меняются. Устройства ищутся раз в 10 минут и при каждой выдаче DHCP-адреса (каждую минуту — при включённой статистике или условии присутствия).
- Устройство, которое роутер ещё ни разу не видел, останавливается на первом же соединении, до любого поиска.
- Флеш пишется не чаще раза в 6 часов (было раз в час), плюс при появлении нового устройства и при остановке.
- Открытые страницы LuCI только читают состояние и больше не пересобирают правила каждые несколько секунд.
- Ускорение пакетов (flow offloading): убраны предупреждение и кнопка «выключить». Оставляйте его включённым, оно бережёт процессор и скорость; открытые соединения заблокированного устройства NetCurfew по-прежнему обрывает.
- Правила перенесены в prerouting с приоритетом mangle - 10: после отслеживания соединений, но всё ещё раньше tproxy и redirect.

</details>

## 1.3.0 — 2026-12-14

- Daily limits: a group can get a number of minutes of internet per day, separately for weekdays and weekends — per device or shared by the whole group. When the time runs out the group is offline until midnight; the group card shows a progress bar and "+15 min", "+30 min", "+1 h" add time for today only.
- Statistics page: minutes online per group and per device for the last 7 or 14 days with the limit line, hours of activity, traffic. A minute counts as online when the device moved at least 100 KB (configurable). Data stays on the router (14 days) and can be turned off in Settings.
- Week grid on the Schedules page: every group's restrictions for the whole week at a glance, with the current moment marked; click a bar to edit that schedule.
- Signed package feed at netcurfew.proskurnin.com/feed for apk (OpenWrt 25.12+) and opkg (23.05 / 24.10). The installer adds the feed and its public key, so updates come with apk upgrade / opkg upgrade. It installs or upgrades only NetCurfew's own packages and never upgrades their dependencies.
- Command line: netcurfew extra <group> <min> adds minutes to today's limit; netcurfew usage [days] prints the statistics.
- After a package upgrade the background service restarts by itself with the new code.

<details><summary>По-русски</summary>

- Дневные лимиты: группе можно дать столько-то минут интернета в день, отдельно для будней и выходных — на каждое устройство или на всю группу вместе. Когда время кончилось, группа без интернета до полуночи; в карточке группы виден прогресс, а «+15 мин», «+30 мин», «+1 ч» добавляют время только на сегодня.
- Страница «Статистика»: минуты в сети по группам и устройствам за 7 или 14 дней с линией лимита, часы активности, трафик. Минута считается активной, если устройство передало хотя бы 100 КБ (настраивается). Данные хранятся на роутере 14 дней, статистику можно выключить в настройках.
- Недельная сетка на странице «Расписания»: ограничения каждой группы на всю неделю на одном экране, текущий момент отмечен; клик по полосе открывает это расписание.
- Подписанный репозиторий пакетов netcurfew.proskurnin.com/feed для apk (OpenWrt 25.12+) и opkg (23.05 / 24.10). Установщик добавляет репозиторий и его открытый ключ, так что обновления приходят через apk upgrade / opkg upgrade. Он ставит и обновляет только пакеты NetCurfew и никогда не обновляет их зависимости.
- Командная строка: netcurfew extra <группа> <мин> добавляет минуты к сегодняшнему лимиту; netcurfew usage [дни] показывает статистику.
- После обновления пакета фоновая служба сама перезапускается с новым кодом.

</details>

## 1.2.0 — 2026-12-14

- Group cards on the Devices page: each group says in words what is happening now — "No internet until 07:00 (Bedtime)", "Internet given until 21:30", "Internet is on".
- Quick decisions for a group or a single device: Give internet for 30 min, 1 h, 3 h or until the current schedule window ends; Turn off for 30 min, 1 h, 2 h or until turned back on; ↺ returns to the schedule. They survive a reboot and run out by themselves.
- The device status shows why and until when: "until 07:00", "given until 21:30", "group turned off".
- Flow offloading: NetCurfew detects software and hardware offloading, warns about it and can turn it off with one click. While it stays on, the firewall is reloaded when a device loses access, so its open connections are cut too.
- Command line: netcurfew allow <group|mac> <min|end>, netcurfew block <group|mac> [min], netcurfew clear <group|mac>.
- Automated tests: unit tests for schedules and decisions, integration tests with real packets in OpenWrt 25.12 and 24.10 containers on every push; release packages are test-installed before publishing.

<details><summary>По-русски</summary>

- Карточки групп на странице «Устройства»: по каждой группе словами видно, что происходит сейчас — «Без интернета до 07:00 (Ночь)», «Интернет выдан до 21:30», «Интернет есть».
- Быстрые решения для группы и для отдельного устройства: «Дать интернет» на 30 минут, 1 час, 3 часа или до конца текущего ограничения; «Отключить» на 30 минут, 1 час, 2 часа или пока не включите; ↺ возвращает расписание. Переживают перезагрузку и заканчиваются сами.
- В статусе устройства видно, почему и до какого времени: «до 07:00», «выдан до 21:30», «группа отключена».
- Ускорение пакетов (flow offloading): NetCurfew распознаёт программное и аппаратное ускорение, предупреждает о нём и выключает его одной кнопкой. Пока ускорение включено, при блокировке устройства межсетевой экран перезагружается, и уже открытые соединения тоже обрываются.
- Командная строка: netcurfew allow <группа|mac> <мин|end>, netcurfew block <группа|mac> [мин], netcurfew clear <группа|mac>.
- Автотесты: модульные тесты расписаний и решений и интеграционные тесты с настоящим трафиком в контейнерах OpenWrt 25.12 и 24.10 на каждый push; пакеты релиза перед публикацией пробно устанавливаются.

</details>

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
