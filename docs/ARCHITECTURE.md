# Architecture

NetCurfew is three small pieces on the router plus a LuCI front end. There is
no compiled code: everything is [ucode](https://ucode.mein.io/) and JavaScript,
so one `all` package fits every target.

```
LuCI views (htdocs/…/view/netcurfew/*.js)
      │  ubus over HTTP (rpcd ACL "luci-app-netcurfew")
      ▼
rpcd plugin  /usr/share/rpcd/ucode/luci.netcurfew ──┐
                                                    │  import
CLI / daemon /usr/sbin/netcurfew ───────────────────┤
      ▲  procd, every minute and on DHCP events     ▼
      │                               core  /usr/share/ucode/netcurfew/core.uc
hotplug.d/dhcp/90-netcurfew                         │  nft -f
                                                    ▼
                                         table inet netcurfew
```

All logic lives in `core.uc`. The rpcd plugin and the CLI are thin wrappers, so
LuCI, the command line and the tests run the same code.

## The minute loop

`netcurfew daemon` is a procd service. A uloop timer calls `tick` every minute;
the DHCP hotplug script calls it as well when a lease changes. A tick:

1. **Expires temporary decisions** in `/etc/netcurfew/overrides.json`.
2. **Collects devices** (`context()`): DHCP leases, `iwinfo` association lists,
   the ARP and NDP tables, the `netcurfew_devices` labels and groups. Devices
   seen behind a MAC-translating repeater are recognised (several IPs on one
   MAC that is not their own) and matched by IPv4 + the repeater's MAC.
3. **Decides** (`evaluate()`) for every group and every device whether it is
   online now, why, and until when.
4. **Builds the nft table** (`build_nft()`, a pure function of the decisions)
   and loads it with `nft -f` only when the text differs from the last one.
   Before replacing the table it reads the byte counters, so no traffic is lost
   from the statistics.
5. **Accounts usage** (`account()`): reads the counters, and for every device
   that moved at least *activity_kb* in the last minute adds one active minute
   to today's usage of the device and of its group.

A lock directory (`/tmp/netcurfew/lock`) keeps a manual `netcurfew tick`, the
hotplug script and the timer from running at the same time. The daemon exits
when `core.uc` or the CLI changes on disk, so procd restarts it with the new
code after a package upgrade.

## Decisions

The first rule that matches wins:

| # | Rule | Reason shown |
|---|---|---|
| 1 | the device's own *Give internet* decision | given until … |
| 2 | the device's own timed *Turn off* | turned off until … |
| 3 | the device's manual off switch | turned off |
| 4 | not assigned to a group, with *block unassigned* on | not assigned |
| 5 | the group's *Turn off* decision | group turned off |
| 6 | the group's *Give internet* decision | given until … |
| 7 | the pause | — (online) |
| 8 | a schedule that restricts the group now | schedule name, until … |
| 9 | the daily limit is used up | limit, until midnight |

The pause lifts 8 and 9 only. A schedule restricts a group when *any* of its
schedules does. "Until" times are computed by stepping minute boundaries of the
schedule windows (overnight windows, date ranges and presence conditions
included), so the UI can say "until 07:00" rather than "for now".

## The nft table

```
table inet netcurfew {
  set allowmac / allow4       online devices (whitelist mode)
  set blockmac / block4 / relay   offline devices (blacklist mode)
  set cnt_up / cnt_up4 / cnt_dn4 / cnt_dn6   per-device byte counters
  chain prerouting  hook prerouting priority raw - 10
      iifname <lan> fib daddr type unicast jump lan_out
  chain lan_out     jump check; upload counters
  chain check       allow/return or drop
  chain postrouting hook postrouting priority 300
      oifname <lan> download counters
}
```

- **Why prerouting `raw - 10`.** Transparent proxies (tproxy, redirect) take
  traffic away before the forward hook. Dropping earlier than any of them is the
  only place that sees every packet from the LAN to the outside.
- **Why `fib daddr type unicast`.** Traffic to the router itself (DNS, DHCP,
  LuCI) and broadcast/multicast are never touched; a blocked device still gets
  an address and can open LuCI.
- **Why a separate table.** fw4 rewrites its own `inet fw4` table on every
  reload. A separate table survives that and is removed in one command.
- **Counters** are nft sets with the `counter` flag, one element per device.
  Upload is counted where the packet enters, download in postrouting on the way
  out to the LAN, so traffic answered by a local proxy is counted too.

## Flow offloading

Offloaded connections bypass every netfilter hook after their first packets.
NetCurfew reads `firewall.@defaults[0].flow_offloading{,_hw}`. While offloading
is on and a device has just lost access, it runs `fw4 reload`: fw4 deletes and
re-creates its flowtable, open connections fall back to the normal path and hit
the drop rule. Counters miss offloaded traffic, which is why the UI suggests
turning offloading off when limits are used.

## State

| Path | Survives reboot | Content |
|---|---|---|
| `/etc/config/netcurfew` | yes | settings, groups, schedules |
| `/etc/config/netcurfew_devices` | yes | labels, groups, manual off switch |
| `/etc/netcurfew/overrides.json` | yes | temporary decisions: `g:<group>`, `d:<mac>`, extra minutes `b:<group>` |
| `/etc/netcurfew/seen.json` | yes, saved hourly | first/last seen per MAC |
| `/etc/netcurfew/usage.json` | yes, saved hourly and on stop | 14 days of minutes, hours and bytes |
| `/etc/netcurfew/oui.txt.gz` | yes | vendor database (optional) |
| `/tmp/netcurfew/` | no | live devices, today's usage, counters, pause |

Writes to flash are limited to changes made by a person plus one save an hour.

## LuCI

Views are plain LuCI JavaScript (`form.Map` for settings and schedules, custom
DOM for the device table, group cards, week grid and statistics). They poll the
`status` and `stats` ubus methods. UI strings go through `_()` and are
translated from `po/`; the compiled Russian catalogue lives in `dist/i18n/`.

## Packages and feed

`Makefile` is a standard LuCI app makefile. GitHub Actions builds the `.apk`
(OpenWrt 25.12+) and `.ipk` (23.05/24.10) with the official SDKs on every tag,
installs them into OpenWrt containers and attaches them to the release.
`tools/publish-feed.sh` turns a release into the signed feed: an apk v3 index
signed with an ECDSA key and an opkg `Packages` index signed with usign.

## Tests

- `tests/unit.uc` calls the core functions with synthetic configs and clocks:
  schedules, overnight windows, decisions, precedence, limits, counters.
- `tests/integration.sh` runs inside an OpenWrt container with two network
  namespaces (a LAN client and an "internet" host) and checks real pings
  through the real nft table: blocking, decisions, offload flush, statistics,
  limits, the daemon.
- `tests/run.sh` runs both in OpenWrt 25.12 and 24.10 containers; CI does the
  same on every push.
