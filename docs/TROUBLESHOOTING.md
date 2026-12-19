# Troubleshooting

Start with what NetCurfew itself thinks:

```sh
netcurfew status | less        # groups, devices, decisions, reasons, "until" times
netcurfew version
logread -e netcurfew | tail -50
nft list table inet netcurfew  # the rules that are loaded right now
```

No table is normal when nothing is restricted right now and statistics are off:
NetCurfew then has no rules at all.

`status` shows for every device whether it is `blocked`, the `reason`
(`schedule`, `limit`, `group`, `manual`, `unassigned`…) and `until_ts`. If
the status is right but the device behaves differently, the problem is in the
packet path (see below). If the status is wrong, check the configuration.

## A device is blocked but still has internet

- **Is filtering on?** Settings → *Enable filtering*, or
  `uci get netcurfew.global.enabled`.
- **Does the device use the router?** A phone on mobile data, a device on a
  second router, a mesh node in router mode or another ISP box are out of reach.
  NetCurfew only sees traffic that enters the router on a LAN interface (the
  ones it watches are listed in `/tmp/netcurfew/live.json` → `ifaces`).
- **Flow offloading.** With software or hardware offloading on, connections
  that were open before the block may continue for a while. NetCurfew reloads
  the firewall once when a device loses access, which cuts them. Check
  `logread -e netcurfew` for "firewall reloaded". Turning offloading off is not
  needed.
- **Another MAC address.** The device may have rotated its private Wi-Fi
  address. Look for a new unassigned entry with the same hostname.
- **A hook earlier than NetCurfew.** NetCurfew drops at prerouting priority
  `mangle - 10` (-160). Packets that are forwarded before that — by a `netdev` ingress
  hook, a bridge-level (`bridge` family) rule or hardware switch offloading —
  never reach it. `nft list hooks` shows what runs where.
- **IPv6 behind a repeater.** Behind a MAC-translating repeater only IPv4 is
  told apart per device.

## A device should be online but is blocked

- `status` → its `reason`:
  - `unassigned`: give it a group on the Devices page, or turn off *Block
    unassigned devices*.
  - `schedule`: the schedule named in `by` restricts its group now. Check the
    week grid on the Schedules page.
  - `limit`: today's minutes are used up. *+15 min* on the group card or
    `netcurfew extra <group> 15`.
  - `manual` / `group`: someone turned it off. ↺ or `netcurfew clear <group|mac>`.
- **Wrong time.** Schedules use the router's local time:
  `date`, *System → System → Timezone*, NTP.

## A device has DNS but no internet (for minutes, then fine again)

The router answers it (DNS, ping to the router work), but new connections to
the internet hang: SYN without a reply. Check NetCurfew first, before proxies
or the service itself.

- Behind a MAC-translating repeater? `ip neigh show <ip>` shows the repeater's
  MAC. The pair must be in the allow set:
  `nft list set inet netcurfew known4 | grep <ip>` — the IP with the MAC from
  `ip neigh`. Up to 1.4.0 only the MAC of the last scan was there, and a
  dual-band repeater that switched its backhaul band cut the client for up to
  10 minutes. Fixed in 1.4.1: the IP is paired with every relay MAC.
- The same IP in the block set too? `nft list set inet netcurfew block4 | grep <ip>`.
  Block wins over allow. Up to 1.4.1 a blocked device that went offline kept
  its last IP there, and the client that DHCP gave this IP to next was cut
  until the blocked device came back. Fixed in 1.4.2: the current holder of
  the IP owns it.
- Drops of the rules since the last change of the rules:
  `nft list chain inet netcurfew lan` (counters).
- `netcurfew tick` rescans now; if that brings the device back, it was this.

## Everyone lost internet

```sh
netcurfew pause 60        # lifts schedules and limits for an hour
/etc/init.d/netcurfew stop   # removes the table completely
```

`stop` takes the rules out at once; `start` puts them back. Disabling the
service (`/etc/init.d/netcurfew disable`) keeps it off after a reboot.

## Statistics are empty or too low

- Statistics are optional and off by default since 1.4: *Settings → Statistics
  and daily limits* (`uci get netcurfew.global.stats` must be `1`). They cost a
  little speed, so turn them on only if you need history or daily limits.
- Statistics start counting when they are turned on; there is no history
  before that.
- A minute counts only when the device moved at least *Activity threshold* KB
  (default 100). An idle phone stays below it on purpose.
- Offloaded traffic is not counted.
- `nft list set inet netcurfew cnt_up` should list the device with a growing
  `bytes` counter.

## The LuCI page is empty or shows an error

After an upgrade the browser or LuCI may keep the old files:

```sh
rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/*
/etc/init.d/rpcd restart
```

then reload the page with Ctrl+F5. The package does this itself after an
install or upgrade. "Access denied" errors on the login page come from LuCI's
own session check and go away after logging in.

## Installing or updating fails

- `UNTRUSTED signature` (apk) or `Signature check failed` (opkg): the feed key
  is missing or different. Run the installer again, or add the key by hand as
  shown in the README, and compare it with `keys/` in this repository.
- `apk update` reports the NetCurfew repository as unavailable: check
  `wget -qO- https://netcurfew.proskurnin.com/feed/VERSION` from the router
  (DNS, time — TLS needs a correct clock).
- Upgrade only NetCurfew, not the whole system:
  `apk upgrade luci-app-netcurfew luci-i18n-netcurfew-ru`. A bare
  `apk upgrade` upgrades every package on the router.

## Reporting a bug

Open an issue with:

- `netcurfew version`, `cat /etc/openwrt_release`;
- `netcurfew status` with MAC addresses and names replaced;
- `nft list table inet netcurfew` (same);
- `logread -e netcurfew | tail -50`;
- what you expected and what happened.
