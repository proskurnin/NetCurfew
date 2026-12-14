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

`netcurfew daemon` is a procd service. The main goal is to stay invisible on the
router: no work in the packet path beyond what a restriction needs, and no
processes started when nothing changes.

A uloop timer runs a **light tick** every minute:

1. **Expires temporary decisions** in `/etc/netcurfew/overrides.json` (written
   only when one actually ran out).
2. **Decides** (`evaluate()`) for every group and every device whether it is
   online now, why, and until when. Input comes from uci and from the device list
   in RAM (`/tmp/netcurfew/live.json`).
3. **Builds the nft table** (`build_nft()`, a pure function of the decisions)
   and compares the text with the applied one. `nft -f` runs only on a
   difference. A light tick starts no external process.
4. **Accounts usage** (`account()`), only with statistics on: reads the
   counters, and for every device that moved at least *activity_kb* in the last
   minute adds one active minute to today's usage of the device and of its group.

A **full tick** also **collects devices** (`scan()`) from the DHCP leases, the
`iwinfo` association lists, the ARP and NDP tables and the `netcurfew_devices`
labels and groups. It also checks that the table is still loaded, since someone
may have flushed the ruleset. Devices seen behind a MAC-translating repeater are
recognised (several IPs on one MAC that is not their own) and matched by IPv4 +
the repeater's MAC. A full tick runs:

- every 10 minutes;
- on every DHCP lease, from the hotplug script (`netcurfew tick`);
- every minute when statistics are on or an enabled schedule has a presence
  condition (`scan_every()`).

The LuCI pages read the state with `status` (`peek()`), which never touches the
rules. Only a change made in the UI applies them.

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

The table holds only what is needed right now. When nothing is restricted and
statistics are off, or NetCurfew is switched off, there is no table at all and
NetCurfew costs nothing in the packet path.

```
table inet netcurfew {
  set block            devices without internet now (by MAC)
  set block4           devices behind a repeater without internet (IPv4 . repeater MAC)
  set relay            MAC-translating repeaters
  set known / known4   every device seen (only with "block unassigned")
  set cnt_up / cnt_up4 / cnt_dn4 / cnt_dn6   byte counters (only with statistics)
  chain prerouting  hook prerouting priority mangle - 10
      iifname <lan> jump lan
  chain lan
      ether saddr @block fib daddr type unicast counter drop
      ip saddr . ether saddr @block4 fib daddr type unicast counter drop
      meta nfproto ipv6 ether saddr @relay ... drop        a blocked device behind a repeater
      ct state new ether saddr != @known ... drop          a device never seen yet
      ct state new ether saddr @relay ip saddr . ether saddr != @known4 ... drop
      upload counters
  chain postrouting hook postrouting priority 300       (only with statistics)
      oifname <lan> download counters
}
```

Every rule appears only when it has something to do. A device with internet
costs one set lookup per packet (`@block`, a miss), plus `@block4` while a device
behind a repeater is blocked. The `known` rules look at `ct state` first, so they
cost nothing for packets of an established connection. A brand-new device is
stopped on its first connection, before any scan has seen it. The DHCP lease
then triggers a full tick, and the device shows up as unassigned.

- **Why prerouting `mangle - 10`.** Transparent proxies (tproxy, redirect) take
  traffic away before the forward hook, so the rules must come earlier. At
  `mangle - 10` connection tracking (-200) has already run, so `ct state` is
  known, and tproxy (`mangle`, -150) and redirect (`dstnat`, -100) come later.
- **Why `fib daddr type unicast`.** Traffic to the router itself (DNS, DHCP,
  LuCI) and broadcast/multicast are never touched; a blocked device still gets
  an address and can open LuCI.
- **Why a separate table.** fw4 rewrites its own `inet fw4` table on every
  reload. A separate table survives that and is removed in one command.
- **Counters** are nft sets with the `counter` flag, one element per device.
  Upload is counted where the packet enters, download in postrouting on the way
  out to the LAN, so traffic answered by a local proxy is counted too.

## Flow offloading

Offloading saves CPU and speed, and NetCurfew works with it on. Offloaded
connections bypass every netfilter hook after their first packets. NetCurfew
reads `firewall.@defaults[0].flow_offloading{,_hw}`. While offloading is on and a
device has just lost access, it runs `fw4 reload`: fw4 deletes and re-creates its
flowtable, open connections fall back to the normal path and hit the drop rule.
This happens once per newly blocked device, not every minute. Counters miss
offloaded traffic, so statistics and limits count less with offloading on.

## State

| Path | Survives reboot | Content |
|---|---|---|
| `/etc/config/netcurfew` | yes | settings, groups, schedules |
| `/etc/config/netcurfew_devices` | yes | labels, groups, manual off switch |
| `/etc/netcurfew/overrides.json` | yes | temporary decisions: `g:<group>`, `d:<mac>`, extra minutes `b:<group>` |
| `/etc/netcurfew/seen.json` | yes, saved when a new device appears, every 6 hours and on stop | first/last seen per MAC |
| `/etc/netcurfew/usage.json` | yes, saved every 6 hours and on stop (statistics only) | 14 days of minutes, hours and bytes |
| `/etc/netcurfew/oui.txt.gz` | yes | vendor database (optional) |
| `/tmp/netcurfew/` | no | live devices, today's usage, counters, pause |

Writes to flash are limited to changes made by a person, a new device, and one
save every 6 hours.

## LuCI

Views are plain LuCI JavaScript (`form.Map` for settings and schedules, custom
DOM for the device table, group cards, week grid and statistics). They poll the
read-only `status` (every 30 s) and `stats` (every 60 s, only with statistics on)
ubus methods, and only while the page is open. UI strings go through `_()` and are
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
  through the real nft table: blocking, a brand-new device, no table when there is
  nothing to do, decisions, offload flush, statistics, limits, the daemon.
- `tests/run.sh` runs both in OpenWrt 25.12 and 24.10 containers; CI does the
  same on every push.
