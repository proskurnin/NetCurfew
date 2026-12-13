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
- **Flow offloading aware.** Offloaded connections skip the firewall. NetCurfew
  detects software and hardware offloading, warns about it with a one-click
  *Turn offloading off*, and while it stays on reloads the firewall whenever a
  device loses access, so already open connections are cut too.
- **Works with transparent proxies.** The rules sit in their own nftables table at
  prerouting `raw - 10`, before tproxy or redirect rules. A plain fw4 forward rule
  misses traffic that a local proxy (sing-box, xray, v2ray, clash…) picks up first.
- **Wi-Fi repeaters.** Repeaters that rewrite client MACs, such as many
  Cudy/TP-Link/Xiaomi extenders in repeater mode, are detected. Clients behind them
  are matched by IP plus the repeater's MAC, so blocking one of them does not cut
  off the whole repeater.
- **Versioned.** The header shows *NetCurfew ● On v1.2.0*; click the version to
  read the release notes ([CHANGELOG.md](CHANGELOG.md)).
- **Tested.** Unit tests for schedules and decisions plus integration tests that
  send real packets through OpenWrt 25.12 and 24.10 containers run on every push
  ([tests/](tests/)).
- **English and Russian UI.**

## Requirements

- OpenWrt 23.05 or newer with firewall4/nftables. Tested on 25.12 (apk).
- `rpcd-mod-ucode`, `ucode-mod-fs`, `ucode-mod-uci`, `ucode-mod-uloop`, `kmod-nft-fib`.
  The installer adds any that are missing.
- About 400 KB of flash for the optional vendor database.

## Install

On the router, as root:

```sh
wget -qO- https://raw.githubusercontent.com/proskurnin/NetCurfew/main/install.sh | sh
```

Or with `uclient-fetch -qO-` if `wget` is not available. Then open **LuCI →
Services → NetCurfew**.

Filtering is **off** after installation. Use this order:

1. **Devices**: give every device a label and a group. Leave the page open for a
   few minutes so phones and TVs show up.
2. **Schedules**: adjust the example *Bedtime* schedule or add your own.
3. **Settings**: turn on *Enable filtering*.

To upgrade, run the same command. Your configuration is kept. To remove:

```sh
wget -qO- https://raw.githubusercontent.com/proskurnin/NetCurfew/main/install.sh | sh -s uninstall
```

### Packages

Every [release](https://github.com/proskurnin/NetCurfew/releases) has ready-made
packages, built with the official OpenWrt SDK. They are architecture-independent.

| OpenWrt | Files | Install (after copying the files to `/tmp`) |
|---|---|---|
| 25.12 and newer | `*.apk` | `apk update && apk add --allow-untrusted /tmp/luci-*netcurfew*.apk` |
| 23.05, 24.10 | `*.ipk` | `opkg update && opkg install /tmp/luci-*netcurfew*.ipk` |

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
  normal path and meet the rules). For exact results turn offloading off:
  *Network → Firewall → Routing/NAT Offloading*, or the button in NetCurfew.
- **Russian UI.** LuCI picks the language from the browser. If you want LuCI's own
  buttons ("Save & Apply" and so on) in Russian too, install `luci-i18n-base-ru`.

## How it works

`netcurfew daemon` (procd service) wakes up every minute and on DHCP events. Each run:

1. Collects clients from DHCP leases, `iwinfo` association lists and the ARP table.
2. Works out which groups are restricted right now.
3. Writes the table `inet netcurfew`, but only when it differs from the current one.

```
table inet netcurfew {
  chain prerouting { type filter hook prerouting priority raw - 10;
    iifname { "br-lan" } fib daddr type unicast jump check }
  chain check {
    ether saddr @allowmac return
    ip saddr . ether saddr @allow4 return     # clients behind repeaters
    counter drop
  }
}
```

Traffic to the router itself (DNS, DHCP, LuCI) and LAN-to-LAN traffic is never
touched.

Files:

| Path | Purpose |
|---|---|
| `/etc/config/netcurfew` | settings, groups, schedules |
| `/etc/config/netcurfew_devices` | device labels and groups |
| `/etc/netcurfew/` | first-seen history, temporary decisions (`overrides.json`), vendor database |
| `/tmp/netcurfew/` | runtime state (`live.json`) |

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
netcurfew tick | sync | oui-update | version
```

Who wins, from strongest: the device's own decision (give / turn off), the
device's manual off switch, *not assigned to a group*, the group's decision,
the pause, the schedules.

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
- Если в межсетевом экране включено ускорение пакетов (flow offloading), NetCurfew
  предупредит и предложит выключить его одной кнопкой. Пока ускорение включено,
  NetCurfew обрывает уже открытые соединения устройства в момент блокировки.
- Таблицу устройств можно сортировать и фильтровать. Подпись и группа
  сохраняются сразу после изменения.
- Работает при включённом прозрачном прокси (sing-box, xray и т. п.) и с
  Wi-Fi-репитерами, которые подменяют MAC-адреса клиентов.

**Установка** (на роутере, под root):

```sh
wget -qO- https://raw.githubusercontent.com/proskurnin/NetCurfew/main/install.sh | sh
```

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
