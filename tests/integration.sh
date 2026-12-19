#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Integration test. Runs inside an OpenWrt rootfs container started with
# --privileged (see tests/run.sh); the container plays the router:
#
#   netns cli (client 10.77.0.2) --veth-- lan0 [router] wan0 --veth-- netns net (192.0.2.2)
#
# Installs the files as the package does, runs the unit tests, checks every
# generated ruleset with `nft -c`, then sends real packets through the router
# while switching schedules, pauses and overrides from the command line and
# the rpcd plugin.
set -u
SRC="${SRC:-/src}"
MAC=02:00:00:00:00:02
FAILS=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; FAILS=$((FAILS + 1)); }
check() { name="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi; }
check_not() { name="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$name"; else ok "$name"; fi; }

mkdir -p /var/lock /var/run /tmp/run /tmp/nft-cases
export TZ="${TZ:-MSK-3}"

# --- dependencies (the package manager would install them), then the files
DEPS="ucode-mod-fs ucode-mod-uci ucode-mod-uloop kmod-nft-fib ip-full"
if command -v apk >/dev/null; then
	apk update >/dev/null 2>&1; apk add $DEPS >/dev/null 2>&1 || echo "warning: apk add failed"
else
	opkg update >/dev/null 2>&1; opkg install $DEPS >/dev/null 2>&1 || echo "warning: opkg install failed"
fi
# --- install like the package
cp -a "$SRC/root/." /
mkdir -p /www && cp -a "$SRC/htdocs/." /www/
chmod 755 /usr/sbin/netcurfew /etc/init.d/netcurfew /etc/hotplug.d/dhcp/90-netcurfew
echo "netcurfew $(netcurfew version) on OpenWrt $(. /etc/openwrt_release; echo "$DISTRIB_RELEASE"), $(nft -v)"

# --- unit tests + nft syntax of every generated ruleset
if ucode "$SRC/tests/unit.uc" /tmp/nft-cases; then ok "unit tests"; else bad "unit tests"; fi
for f in /tmp/nft-cases/*.nft; do
	check "nft -c $(basename "$f")" nft -c -f "$f"
done

# --- rpcd plugin loads and exposes every method the ACL grants
methods=$(ucode -e 'let o = loadfile("/usr/share/rpcd/ucode/luci.netcurfew")()["luci.netcurfew"]; print(join(" ", sort(keys(o))));')
for m in $(ucode -l fs -e 'let a = json(fs.readfile("/usr/share/rpcd/acl.d/luci-app-netcurfew.json"))["luci-app-netcurfew"]; print(join(" ", [...a.read.ubus["luci.netcurfew"], ...a.write.ubus["luci.netcurfew"]]));' 2>/dev/null || true); do
	case " $methods " in *" $m "*) ok "rpcd method $m";; *) bad "rpcd method $m missing (has: $methods)";; esac
done

# --- network
ip netns add cli && ip netns add net || { bad "netns (ip-full) not available"; exit 1; }
ip link add lan0 type veth peer name c0
ip link add wan0 type veth peer name n0
ip link set c0 netns cli; ip link set n0 netns net
ip addr add 10.77.0.1/24 dev lan0; ip link set lan0 up
ip addr add 192.0.2.1/24 dev wan0; ip link set wan0 up
ip netns exec cli ip link set c0 address $MAC
ip netns exec cli ip addr add 10.77.0.2/24 dev c0
ip netns exec cli ip link set c0 up; ip netns exec cli ip link set lo up
ip netns exec cli ip route add default via 10.77.0.1
ip netns exec net ip addr add 192.0.2.2/24 dev n0
ip netns exec net ip link set n0 up
ip netns exec net ip route add 10.77.0.0/24 via 192.0.2.1
echo 1 > /proc/sys/net/ipv4/ip_forward

online() { ip netns exec cli ping -c1 -W1 192.0.2.2; }
check "baseline: client reaches the internet" online

# --- configuration: the client is in "kids", a whole-day schedule restricts kids
uci -q batch <<EOF
set netcurfew.global.enabled='1'
set netcurfew.global.block_unassigned='1'
set netcurfew.@schedule[0].start='00:00'
set netcurfew.@schedule[0].end='00:00'
set netcurfew_devices.d020000000002=device
set netcurfew_devices.d020000000002.mac='$MAC'
set netcurfew_devices.d020000000002.group='kids'
set netcurfew_devices.d020000000002.label='Test client'
commit
EOF
# what a scan would have found (scan itself needs ubus/netifd)
mkdir -p /tmp/netcurfew
live() {
	printf '{"ts":%s,"ifaces":["lan0"],"devices":{"%s":{"mac":"%s","ip":"10.77.0.2","hostname":"client","online":true}}}' \
		"$(date +%s)" "$MAC" "$MAC" > /tmp/netcurfew/live.json
}
live
st() { netcurfew status; }
jq_dev() { ucode -l fs -e "let s = json(fs.readfile('/tmp/st.json')); let d = filter(s.devices, d => d.mac == '$MAC')[0]; print(d.$1);"; }
jq_grp() { ucode -l fs -e "let s = json(fs.readfile('/tmp/st.json')); let g = filter(s.groups, g => g.id == '$1')[0]; print(g.$2);"; }

netcurfew sync
check "table created" nft list table inet netcurfew
check_not "schedule: no internet" online
st > /tmp/st.json
check "status: reason schedule" test "$(jq_dev reason)" = schedule
check "status: until midnight" test "$(jq_dev until_ts)" -gt "$(date +%s)"

netcurfew allow kids 30
check "group allow 30 min: online" online
st > /tmp/st.json
check "status: group_override" test "$(jq_dev reason)" = group_override
check "overrides.json written" grep -q '"g:kids"' /etc/netcurfew/overrides.json
netcurfew clear kids
check_not "group clear: back to schedule" online

netcurfew allow $MAC end
check "device allow until end of window: online" online
st > /tmp/st.json
check "status: device override" test "$(jq_dev reason)" = override
netcurfew clear $MAC
check_not "device clear: offline again" online

netcurfew pause 5
check "pause: online" online
netcurfew pause 0
check_not "pause cancelled: offline" online

uci set netcurfew.@schedule[0].enabled='0'; uci commit netcurfew
netcurfew sync
check "schedule off: online" online
netcurfew block kids 5
check_not "group block 5 min: offline" online
st > /tmp/st.json
check "status: reason group" test "$(jq_dev reason)" = group
check "status: group until set" test "$(jq_grp kids until_ts)" -gt "$(date +%s)"
netcurfew clear kids
check "group block cleared: online" online

netcurfew block $MAC
check_not "manual off: offline" online
st > /tmp/st.json
check "status: manual flag" test "$(jq_dev manual)" = true
netcurfew allow $MAC 10
check "device allow beats manual off: online" online
netcurfew unblock $MAC
check "unblock: online" online
check "unblock removes the manual flag" test -z "$(uci -q get netcurfew_devices.d020000000002.blocked)"

netcurfew block $MAC 1
check_not "timed device block: offline" online
# an expired override is removed on the next tick and the device is back
ucode -l fs -e "let o = json(fs.readfile('/etc/netcurfew/overrides.json')); o['d:$MAC'].until = time() - 1; fs.writefile('/etc/netcurfew/overrides.json', sprintf('%J', o));"
ucode -e "import * as core from 'netcurfew.core'; core.expire_overrides(core.load_config(), time());"
check "expired override removed" sh -c "! grep -q 'd:$MAC' /etc/netcurfew/overrides.json"
netcurfew sync
check "expired block: online" online

uci delete netcurfew_devices.d020000000002.group; uci commit netcurfew_devices
netcurfew sync
check_not "unassigned: offline" online
uci set netcurfew.global.block_unassigned='0'; uci commit netcurfew
netcurfew sync
check "unassigned allowed when the option is off: online" online
check_not "nothing to restrict: no table at all" nft list table inet netcurfew
uci set netcurfew_devices.d020000000002.group='kids'; uci set netcurfew.global.block_unassigned='1'
uci set netcurfew.@schedule[0].enabled='0'; uci commit
netcurfew sync
check "known device, nothing blocked: online" online
# a device the router has never seen is stopped on its first connection,
# before any scan: here the client just changes its MAC address
ip netns exec cli ip link set c0 address 02:00:00:00:00:99
check_not "brand new device: offline before the scan" online
ip netns exec cli ip link set c0 address $MAC
check "known again: online" online
# behind a dual-band MAC-translating repeater: the same client arrives with
# either relay MAC and the repeater may switch at any moment (Baz/RE3000 19.12)
RA=02:00:00:00:0a:01; RB=02:00:00:00:0b:01
printf '{"ts":%s,"ifaces":["lan0"],"devices":{"%s":{"mac":"%s","ip":"10.77.0.2","hostname":"client","online":true,"via":"%s"},"%s":{"mac":"%s","ip":"","online":true,"relay":true},"%s":{"mac":"%s","ip":"","online":true,"relay":true}}}' \
	"$(date +%s)" "$MAC" "$MAC" "$RA" "$RA" "$RA" "$RB" "$RB" > /tmp/netcurfew/live.json
netcurfew sync
ip netns exec cli ip link set c0 address $RA
check "relay: known client via relay MAC A online" online
ip netns exec cli ip link set c0 address $RB
check "relay: same client after switch to relay MAC B online" online
uci set netcurfew.@schedule[0].enabled='1'; uci commit; netcurfew sync
check_not "relay: blocked client offline via relay MAC B" online
ip netns exec cli ip link set c0 address $RA
check_not "relay: blocked client offline via relay MAC A" online
uci set netcurfew.@schedule[0].enabled='0'; uci commit
ip netns exec cli ip link set c0 address $MAC
live; netcurfew sync
check "relay test cleaned up: online" online
uci set netcurfew.@schedule[0].enabled='1'; uci commit

# --- errors are reported
check_not "unknown group rejected" netcurfew allow nosuchgroup 10
check_not "bad minutes rejected" netcurfew allow kids abc
check_not "allow without duration rejected" netcurfew allow kids 0

# --- rpcd plugin calls
rpc() { ucode -e "let o = loadfile('/usr/share/rpcd/ucode/luci.netcurfew')()['luci.netcurfew']; let r = o['$1'].call({ args: $2 }); print(r.error ?? 'ok');"; }
check "rpc override allow" test "$(rpc override '{ target: "group", id: "kids", action: "allow", minutes: 15 }')" = ok
check "rpc: online" online
check "rpc override clear" test "$(rpc override '{ target: "group", id: "kids", action: "clear", minutes: 0 }')" = ok
check_not "rpc: offline" online
check "rpc rejects a bad target" test "$(rpc override '{ target: "x", id: "kids", action: "allow", minutes: 15 }')" != ok
check "rpc legacy set_device" test "$(rpc set_device "{ mac: '$MAC', blocked: true }")" = ok
check "rpc legacy set_device off" test "$(rpc set_device "{ mac: '$MAC', blocked: false }")" = ok

# --- traffic statistics and daily limits
uci set netcurfew.@schedule[0].enabled='0'; uci set netcurfew.global.activity_kb='1'; uci commit netcurfew
netcurfew sync
check_not "statistics off by default: no counters" sh -c "nft list table inet netcurfew | grep -q cnt_"
uci set netcurfew.global.stats='1'; uci commit netcurfew
netcurfew sync
check "counter sets present" sh -c "nft list set inet netcurfew cnt_up | grep -q '$MAC'"
check "download counter by IP" sh -c "nft list set inet netcurfew cnt_dn4 | grep -q '10.77.0.2'"
burst() { for _ in $(seq "$1"); do ip netns exec cli ping -c1 -W1 -s 1200 192.0.2.2 >/dev/null; done; }
acct() { ucode -e "import * as core from 'netcurfew.core'; core.account(core.load_config(), time() + $1);"; }
usage_of() { ucode -l fs -e "let u = json(fs.readfile('/tmp/netcurfew/usage.json')); let d = u.days[sort(keys(u.days))[-1]].d['$MAC']; print(d ? d.$1 : 0);"; }
acct 0                                                  # first reading only sets the baseline
burst 20
acct 60
check "active minute counted" test "$(usage_of m)" = 1
check "upload bytes counted" test "$(usage_of u)" -gt 20000
check "download bytes counted" test "$(usage_of n)" -gt 20000
acct 61
check "no extra minute within the same minute" test "$(usage_of m)" = 1
acct 120
check "idle minute not counted" test "$(usage_of m)" = 1
# a ruleset change keeps the bytes counted so far
before=$(usage_of u)
burst 10
uci set netcurfew_devices.d020000000002.label='Renamed'; uci commit netcurfew_devices
netcurfew block kids 1; netcurfew clear kids
acct 180
check "bytes survive a table rebuild" test "$(usage_of u)" -gt $((before + 10000))

uci set netcurfew.kids.limit_weekday='1'; uci set netcurfew.kids.limit_weekend='1'; uci set netcurfew.kids.limit_per='group'; uci commit netcurfew
netcurfew sync
check_not "group limit used up: offline" online
st > /tmp/st.json
check "status: reason limit" test "$(jq_dev reason)" = limit
netcurfew extra kids 5
check "extra time: online" online
st > /tmp/st.json
check "status: limit with extra" test "$(jq_grp kids limit.minutes)" = 6
uci set netcurfew.kids.limit_per='device'; uci commit netcurfew
netcurfew sync
check "device limit counts the device: still online with extra" online
uci delete netcurfew.kids.limit_weekday; uci delete netcurfew.kids.limit_weekend; uci commit netcurfew
check "usage command" sh -c "netcurfew usage | grep -q '$MAC'"
check "rpc stats" test "$(ucode -e "let o = loadfile('/usr/share/rpcd/ucode/luci.netcurfew')()['luci.netcurfew']; print(length(o.stats.call({ args: { days: 7 } }).days));")" = 7
netcurfew sync

# --- flow offloading: newly blocked devices make fw4 re-create its flowtable
uci set netcurfew.@schedule[0].enabled='0'; uci commit netcurfew; netcurfew sync
uci -q set firewall.@defaults[0].flow_offloading='1'; uci commit firewall
rm -f /tmp/netcurfew/offload_flushed
st > /tmp/st.json
check "status: offload detected" test "$(ucode -l fs -e "print(json(fs.readfile('/tmp/st.json')).offload.sw)")" = true
check_not "no flush while nobody is newly blocked" test -f /tmp/netcurfew/offload_flushed
netcurfew block kids 5
check "flush after a new block" test -f /tmp/netcurfew/offload_flushed
check_not "still offline after the flush" online
netcurfew clear kids
check "offload_disable via rpc" test "$(rpc offload_disable '{}')" = ok
check "flow_offloading removed" test -z "$(uci -q get firewall.@defaults[0].flow_offloading)"

# --- the daemon starts and keeps running
netcurfew daemon & dpid=$!
sleep 2
check "daemon runs" kill -0 $dpid
check "daemon scanned" test -s /tmp/netcurfew/live.json
kill $dpid 2>/dev/null; wait $dpid 2>/dev/null
live
check_not "daemon exit removes the table" nft list table inet netcurfew
netcurfew sync

# --- disable and stop
uci set netcurfew.@schedule[0].enabled='1'; uci set netcurfew.global.enabled='0'; uci commit netcurfew
st > /dev/null
check "status only reads: rules untouched" nft list table inet netcurfew
netcurfew sync
check "disabled: online" online
check_not "disabled: no table at all (no counting either)" nft list table inet netcurfew
check "disabled: usage kept" grep -q "$MAC" /tmp/netcurfew/usage.json
netcurfew stop
check_not "stop removes the table" nft list table inet netcurfew
check "stop saves usage to flash" grep -q "$MAC" /etc/netcurfew/usage.json

echo
if [ "$FAILS" = 0 ]; then echo "ALL PASSED"; else echo "$FAILS FAILED"; fi
exit "$FAILS"
