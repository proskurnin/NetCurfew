# NetCurfew

Per-device internet schedules for OpenWrt, with a LuCI interface
(package `luci-app-netcurfew`).

**Website:** https://netcurfew.proskurnin.com

You sort the devices on your LAN into groups (Kids, Adults, Smart home…) and attach
schedules to the groups: "no internet for Kids from 22:00 to 07:00", "Kids only
online 16:00–18:00 on weekdays", "block the console while a parent's phone is
away". Devices nobody has assigned yet stay offline, so a new phone or a
randomized Wi-Fi address cannot skip the rules.

[Русская версия ниже](#по-русски)

## Features

- **Light on the router.** When nothing is restricted NetCurfew has no firewall
  rules at all. When something is, a device with internet costs one set lookup
  per packet, so the speed stays the same. Once a minute the service checks the
  schedules in memory and runs `nft` only when something has changed. It looks for
  new devices every 10 minutes and on every DHCP lease. Flash is written every
  6 hours at most. Statistics and daily limits are optional and off by default.
- **On/Off at a glance.** The page header shows *NetCurfew ● On* (pulsing green)
  or *● Off* (red).
- **Devices table.** Every client seen on the LAN, with MAC, IP, hostname, vendor
  (from the Wireshark OUI database), Wi-Fi/wired, first and last seen. You can sort
  by any column, filter by text, group or status, and edit the label and group inline.
  Changes are saved as soon as you make them.
- **Group cards.** Every group shows its state in words: *No internet until 07:00
  (Bedtime)*, *Internet given until 21:30*, *Internet is on*.
- **Quick decisions for a group or a device.** *Give internet* for 30 min, 1 h,
  3 h or until the current schedule window ends ("let them finish the film");
  *Turn off* for 30 min, 1 h, 2 h or until you turn it back on. One click on ↺
  returns to the schedule. Temporary decisions survive a reboot and run out by
  themselves.
- **Daily limits** (optional, need statistics). A group can get a number of minutes of internet per day,
  separately for weekdays and weekends, either per device or shared by the whole
  group. When the time is up the group is offline until midnight. The group card
  shows a progress bar; *+15 min*, *+30 min*, *+1 h* add time for today only.
- **Statistics** (optional, off by default). Minutes online per group and per device for the last 7 or 14
  days, with the limit line, the hours of the day the device was active and its
  traffic. A minute counts as online when the device moved at least 100 KB
  (configurable). Nothing leaves the router; 14 days are kept. Counting costs a
  little speed: every packet of your devices also passes a traffic counter.
- **Week grid.** The Schedules page draws every group's restrictions for the
  whole week, with the current moment marked. Click a bar to edit its schedule.
- **Unassigned devices have no internet.** Whitelist mode is the default. You can
  switch to blacklist mode, where only scheduled groups are restricted.
- **Groups with icons** (🧒 Kids, 🧑 Adults, 🏠 Smart home, 📡 Network…), any
  number, editable.
- **Several schedules.** Each schedule has:
  - one or more groups;
  - an action: *block inside the window* or *allow only inside the window*;
  - days of the week and a start and end time, 24-hour (overnight windows work);
  - an optional date range;
  - an optional presence trigger: the schedule applies only while a chosen device
    is home, or only while it is away.
- **Pause.** One click lets everyone online for 30 min, 1 h, 2 h or a custom number
  of minutes, with a live countdown. The pause lifts schedules only: unassigned
  devices stay offline.
- **Works with flow offloading.** Keep offloading on: it saves CPU and speed.
  Offloaded connections skip the firewall, so whenever a device loses access
  NetCurfew reloads the firewall once and the device's open connections are cut too.
- **Works with transparent proxies.** The rules sit in their own nftables table at
  prerouting `mangle - 10`, after connection tracking and before tproxy or
  redirect rules. A plain fw4 forward rule
  misses traffic that a local proxy (sing-box, xray, v2ray, clash…) picks up first.
- **Wi-Fi repeaters.** Repeaters that rewrite client MACs, such as many
  Cudy/TP-Link/Xiaomi extenders in repeater mode, are detected. Clients behind them
  are matched by IP plus the repeater's MAC, so blocking one of them does not cut
  off the whole repeater.
- **Versioned.** The header shows *NetCurfew ● On v1.4.0*; click the version to
  read the release notes ([CHANGELOG.md](CHANGELOG.md)).
- **Tested.** Unit tests for schedules and decisions plus integration tests that
  send real packets through OpenWrt 25.12 and 24.10 containers run on every push
  ([tests/](tests/)).
- **Signed package feed.** Updates come with `apk upgrade` / `opkg upgrade`;
  the indexes are signed and checked against the public key the installer adds.
- **English and Russian UI.**

## Requirements

- OpenWrt 23.05 or newer with firewall4/nftables. Tested on 25.12 (apk).
- `rpcd-mod-ucode`, `ucode-mod-fs`, `ucode-mod-uci`, `ucode-mod-uloop`, `kmod-nft-fib`.
  The package manager adds any that are missing. Packages that are already
  installed are not upgraded.
- About 400 KB of flash for the optional vendor database.

## Install

On the router, as root:

```sh
wget -qO- https://netcurfew.proskurnin.com/install.sh | sh
```

Or with `uclient-fetch -qO-` if `wget` is not available. The installer adds the
NetCurfew package feed and its public key, then installs `luci-app-netcurfew` and
`luci-i18n-netcurfew-ru`. It never upgrades other packages. Then open **LuCI →
Services → NetCurfew**.

Filtering is **off** after installation. Use this order:

1. **Devices**: give every device a label and a group. Leave the page open for a
   few minutes so phones and TVs show up.
2. **Schedules**: adjust the example *Bedtime* schedule or add your own.
3. **Settings**: turn on *Enable filtering*.

Updates come from the feed, your configuration is kept:

```sh
apk update && apk upgrade luci-app-netcurfew luci-i18n-netcurfew-ru    # OpenWrt 25.12+
opkg update && opkg upgrade luci-app-netcurfew luci-i18n-netcurfew-ru  # 23.05, 24.10
```

Running the installer again does the same. To remove the packages and the feed
(settings stay in `/etc/config`):

```sh
wget -qO- https://netcurfew.proskurnin.com/install.sh | sh -s uninstall
```

The installer is also at
`https://raw.githubusercontent.com/proskurnin/NetCurfew/main/install.sh`.
`sh install.sh source` installs straight from the GitHub sources without a
package, as versions before 1.2 did.

### Package feed

`https://netcurfew.proskurnin.com/feed/` serves `apk/packages.adb` (signed with
the key in [`keys/netcurfew-apk.pem`](keys/netcurfew-apk.pem)) and
`ipk/Packages` + `Packages.sig` (usign key
[`keys/netcurfew-opkg.pub`](keys/netcurfew-opkg.pub), fingerprint
`d4b3a77328163bfe`). To add it by hand:

```sh
# OpenWrt 25.12+ (apk)
wget -O /etc/apk/keys/netcurfew.pem https://netcurfew.proskurnin.com/feed/netcurfew-apk.pem
echo https://netcurfew.proskurnin.com/feed/apk/packages.adb > /etc/apk/repositories.d/netcurfew.list
apk update && apk add luci-app-netcurfew luci-i18n-netcurfew-ru

# OpenWrt 23.05, 24.10 (opkg)
wget -O /etc/opkg/keys/d4b3a77328163bfe https://netcurfew.proskurnin.com/feed/netcurfew-opkg.pub
echo 'src/gz netcurfew https://netcurfew.proskurnin.com/feed/ipk' >> /etc/opkg/customfeeds.conf
opkg update && opkg install luci-app-netcurfew luci-i18n-netcurfew-ru
```

Compare the keys with the ones in this repository before trusting them.

### Packages

Every [release](https://github.com/proskurnin/NetCurfew/releases) also has the
package files, built with the official OpenWrt SDK. They are
architecture-independent.

| OpenWrt | Files | Install (after copying the files to `/tmp`) |
|---|---|---|
| 25.12 and newer | `*.apk` | `apk add --allow-untrusted /tmp/luci-*netcurfew*.apk` |
| 23.05, 24.10 | `*.ipk` | `opkg install /tmp/luci-*netcurfew*.ipk` |

`luci-i18n-netcurfew-ru` (Russian translation) is optional.

### Building the packages yourself

```sh
tools/build-packages.sh stable      # .apk with the SDK of the current release
tools/build-packages.sh oldstable   # .ipk with the SDK of the previous release
```

The script downloads the x86/64 SDK, checks its checksum, fetches the base and
LuCI feeds and runs `make package/luci-app-netcurfew/compile`. Results go to
`dist/packages/`. The same script runs in GitHub Actions on every `v*` tag.

## Things to know

- **Private Wi-Fi addresses.** iOS, Android and Windows can use a random MAC
  address per network, and some rotate it. A rotated address looks like a new,
  unassigned device and goes offline. For devices that must stay online, set the
  private address to *Fixed* (iOS 18+) or turn it off for your home network.
  Do the same for children's devices, so their schedules keep applying.
- **Only traffic that passes the router is filtered.** A device on another router,
  for example a mesh node in router mode or a second ISP box, is out of reach. So
  is a phone on mobile data.
- **IPv6.** Clients are matched by MAC, so IPv6 traffic from a directly connected
  device is filtered as well. Behind a MAC-translating repeater only IPv4 can be
  told apart per device. When a device behind a repeater is blocked, IPv6 from
  that repeater is blocked as a whole.
- **Flow offloading.** With software or hardware offloading on, established
  connections bypass every firewall hook. NetCurfew reloads fw4 when a device
  loses access (fw4 re-creates its flowtable, open connections fall back to the
  normal path and meet the rules). There is no need to turn offloading off.
- **Statistics and limits are optional** (Settings → *Statistics and daily
  limits*, off by default). They count only traffic that passes the router's
  firewall, so with offloading on they count less. A device counts as online in a minute when it moved at least
  *Activity threshold* KB (Settings, default 100): background chatter of an idle
  phone stays below it, a video or a game does not. Behind a MAC-translating
  repeater devices are told apart by IPv4 only.
- **Speed.** With nothing restricted there are no rules and no cost. With
  restrictions, a stress test (one core, 2.5 Gbit/s forwarded, offloading off)
  loses about 5–7% of throughput to the lookup; with flow offloading on the loss
  is zero. Statistics add a few percent. A router that is faster than the
  internet line shows no difference at all.
- **Russian UI.** LuCI picks the language from the browser. If you want LuCI's own
  buttons ("Save & Apply" and so on) in Russian too, install `luci-i18n-base-ru`.

## How it works

`netcurfew daemon` (procd service) runs once a minute:

1. Works out which groups and devices are restricted right now (decisions,
   schedules, limits) from files in RAM. No external commands are started.
2. Builds the table `inet netcurfew` as text and calls `nft` only when it differs
   from the applied one.
3. With statistics on, reads the byte counters and adds the active minutes to
   today's usage.

Every 10 minutes, and on every DHCP lease, it also looks for devices in the DHCP
leases, the `iwinfo` association lists and the ARP/NDP tables. With statistics on,
or when a schedule depends on a device being at home, it looks every minute.

The table contains only what is needed right now. When nothing is restricted and
statistics are off, there is no table at all. A typical evening:

```
table inet netcurfew {
  set block { type ether_addr; elements = { <kids' phones> } }
  set known { type ether_addr; elements = { <every device seen> } }
  chain prerouting { type filter hook prerouting priority mangle - 10;
    iifname "br-lan" jump lan }
  chain lan {
    ether saddr @block fib daddr type unicast counter drop
    ct state new ether saddr != @known fib daddr type unicast counter drop   # a device never seen yet
  }
}
```

A device with internet costs one set lookup per packet (`@block`, a miss). The
second rule looks only at the first packet of a connection. Devices behind a
MAC-translating repeater add `block4`/`known4` rules keyed by IPv4 and the
repeater's MAC. Statistics add counter sets (`cnt_up`, `cnt_up4`, `cnt_dn4`,
`cnt_dn6`) and a postrouting chain for downloads. Traffic to the router itself
(DNS, DHCP, LuCI) and LAN-to-LAN traffic is never touched.

Files:

| Path | Purpose |
|---|---|
| `/etc/config/netcurfew` | settings, groups, schedules |
| `/etc/config/netcurfew_devices` | device labels and groups |
| `/etc/netcurfew/` | first-seen history, temporary decisions and extra minutes (`overrides.json`), statistics saved every 6 hours (`usage.json`), vendor database |
| `/tmp/netcurfew/` | runtime state (`live.json`, today's `usage.json`, counters) |

Command line:

```sh
netcurfew status                 # JSON: groups, devices, reasons, "until" times
netcurfew pause 60               # everyone online for an hour (0 cancels)
netcurfew allow kids 30          # group "kids" online for 30 minutes
netcurfew allow kids end         # ... until the current schedule window ends
netcurfew block kids 60          # group offline for an hour (no minutes: until cleared)
netcurfew block aa:bb:cc:dd:ee:ff     # device offline until "clear" / "unblock"
netcurfew allow aa:bb:cc:dd:ee:ff 60  # device online for an hour, whatever else says
netcurfew clear kids             # back to the schedule
netcurfew extra kids 30          # 30 more minutes of today's limit
netcurfew usage 7                # minutes online and traffic, last 7 days
netcurfew tick | sync | oui-update | version
```

Who wins, from strongest: the device's own decision (give / turn off), the
device's manual off switch, *not assigned to a group*, the group's decision,
the pause, the schedules, the daily limit. The pause lifts schedules and limits.

## Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how the pieces fit, the minute
  loop, decisions, the nft table, state files.
- [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md): what to check when a
  device is or is not blocked, empty statistics, install problems.
- [SECURITY.md](SECURITY.md): reporting vulnerabilities, signing keys, limits
  of what NetCurfew protects against.

## Releases

Release notes live in `htdocs/luci-static/resources/netcurfew/releases.json`;
LuCI shows them when you click the version, and `CHANGELOG.md` is generated
from the same file. To release: add an entry on top of `releases.json`, bump
`PKG_VERSION` in the Makefile and `VERSION` in `core.uc`, run
`python3 tools/release.py` (it checks that the three match and rewrites
`CHANGELOG.md`), commit and tag `vX.Y.Z`.

## Translations

Strings are in `po/`. After editing `po/ru/netcurfew.po`, rebuild the catalogue that the
installer ships:

```sh
python3 tools/i18n-scan.py   # rewrites po/templates/netcurfew.pot
python3 tools/po2lmo.py po/ru/netcurfew.po dist/i18n/netcurfew.ru.lmo
```

## License

Apache-2.0

---

## По-русски

**NetCurfew** задаёт расписание доступа в интернет для устройств
домашней сети на роутере с OpenWrt. Настраивается через LuCI.

- Устройства разбиваются на группы: «Дети», «Взрослые», «Умный дом» и другие.
- Для групп создаются расписания. Например: «детям без интернета с 22:00 до 07:00»,
  «приставка работает только с 16:00 до 18:00 по будням», «пока телефона мамы
  нет дома, у детей нет интернета».
- **Неразобранные устройства всегда без интернета.** Новый телефон или случайный
  MAC-адрес не обойдут правила.
- Кнопки «Дать интернет всем на 30 мин / 1 ч / 2 ч» и поле для своего значения,
  с обратным отсчётом. Неразобранные устройства пауза не включает.
- Карточка каждой группы: «Без интернета до 07:00 (Ночь)», «Интернет выдан до 21:30»,
  «Интернет есть».
- Быстрые решения для группы и для устройства: «Дать интернет» на 30 минут, 1 час,
  3 часа или до конца текущего ограничения («пусть досмотрит фильм»); «Отключить»
  на 30 минут, 1 час, 2 часа или пока не включите. Кнопка ↺ возвращает расписание.
  Временные решения переживают перезагрузку и заканчиваются сами.
- **Лёгкий для роутера.** Когда ничего не ограничено, правил в файрволе нет
  совсем. Когда ограничено, устройство с интернетом стоит одной проверки по
  таблице на пакет: скорость не падает. Раз в минуту сервис сверяет расписания в
  памяти и вызывает `nft`, только если что-то изменилось. Флеш пишется не чаще
  раза в 6 часов.
- Ускорение пакетов (flow offloading) выключать не нужно. В момент блокировки
  NetCurfew один раз перезагружает файрвол и обрывает уже открытые соединения
  устройства.
- Необязательно, по умолчанию выключено: статистика и дневные лимиты. Включаются
  в настройках; подсчёт трафика немного снижает скорость.
- Дневные лимиты: группе можно дать столько-то минут интернета в день, отдельно
  для будней и выходных, на каждое устройство или на всю группу вместе. Когда
  время кончилось, группа без интернета до полуночи. «+15 мин», «+30 мин», «+1 ч»
  добавляют время только на сегодня.
- Страница «Статистика»: сколько минут каждая группа и каждое устройство были в
  сети за 7 или 14 дней, в какие часы и сколько трафика. Данные не покидают роутер.
- Недельная сетка на странице «Расписания»: все ограничения на неделю на одном
  экране.
- Таблицу устройств можно сортировать и фильтровать. Подпись и группа
  сохраняются сразу после изменения.
- Работает при включённом прозрачном прокси (sing-box, xray и т. п.) и с
  Wi-Fi-репитерами, которые подменяют MAC-адреса клиентов.

**Установка** (на роутере, под root):

```sh
wget -qO- https://netcurfew.proskurnin.com/install.sh | sh
```

Установщик подключает подписанный репозиторий пакетов NetCurfew и ставит
`luci-app-netcurfew` и `luci-i18n-netcurfew-ru`. Другие пакеты он не обновляет.
Обновление потом:
`apk update && apk upgrade luci-app-netcurfew luci-i18n-netcurfew-ru`
(OpenWrt 25.12+) или
`opkg update && opkg upgrade luci-app-netcurfew luci-i18n-netcurfew-ru`
(23.05, 24.10). Настройки сохраняются.

После установки откройте **LuCI → Службы → NetCurfew**. Фильтр после
установки выключен. Порядок такой:

1. На вкладке «Устройства» подпишите все устройства и назначьте им группы.
2. На вкладке «Расписания» поправьте пример или создайте свои расписания.
3. На вкладке «Настройки» включите фильтр.

Русский язык включается автоматически, если браузер на русском. Чтобы
перевести и стандартные кнопки LuCI, установите пакет `luci-i18n-base-ru`.

На телефонах, которые всегда должны быть в сети, отключите «Частный адрес
Wi-Fi» или выберите «Фиксированный». Иначе после смены адреса телефон будет
считаться новым неразобранным устройством и останется без интернета.
