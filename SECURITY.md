# Security

## Reporting a vulnerability

Please report security problems privately through GitHub: **Security →
Report a vulnerability** in this repository. If that button is not available,
open an ordinary issue that only asks for a private contact, without details.

You can expect an answer within a week. Fixes go into the next release; the
release notes say what was fixed once the fix is out.

Only the latest release is supported. Upgrade with
`apk upgrade luci-app-netcurfew luci-i18n-netcurfew-ru` (OpenWrt 25.12+) or
`opkg upgrade luci-app-netcurfew luci-i18n-netcurfew-ru` (23.05 / 24.10).

## Package signing keys

The feed at `https://netcurfew.proskurnin.com/feed/` is signed. Its public
keys are in [`keys/`](keys/); compare them with what the installer downloads
before trusting it.

| Package manager | File | Fingerprint |
|---|---|---|
| apk (OpenWrt 25.12+) | `keys/netcurfew-apk.pem` (ECDSA P-256) | SHA-256 of the DER public key: `271a496b0c615ef40dfebf9a866734fd2aac053c26c3f9145a443ddbdc2f8163` |
| opkg (23.05 / 24.10) | `keys/netcurfew-opkg.pub` (usign / Ed25519) | `d4b3a77328163bfe` (`usign -F -p keys/netcurfew-opkg.pub`) |

The private keys never enter this repository or CI. The packages themselves
are built by GitHub Actions from the tagged sources; every release lists their
SHA-256 sums in `SHA256SUMS`.

## What NetCurfew is and is not

NetCurfew is a household tool for schedules and limits. It is not a security
boundary against a determined user with access to the network:

- **MAC addresses can be changed.** Devices are recognised by MAC address. A
  device that copies the address of an allowed device gets its access. Keeping
  unassigned devices offline (the default) stops new and random addresses, not
  copied ones.
- **Other ways out.** Mobile data, a neighbour's Wi-Fi or a VPN through another
  network are out of the router's reach.
- **The router itself.** Anyone with the LuCI or SSH password, or physical
  access to reset the router, can turn NetCurfew off. Use a strong password.

## What NetCurfew does on the router

- Runs as root (procd service, rpcd plugin), like every LuCI app.
- LuCI access goes through the rpcd ACL group `luci-app-netcurfew`: read access
  for status and statistics, write access for changes. Users without that group
  in their LuCI session cannot use the page.
- Connects to the internet only when you click *Update vendor database*
  (`https://www.wireshark.org/download/automated/data/manuf`) and, through the
  package manager, to the feed. There is no telemetry.
- Statistics (minutes and bytes per device) stay on the router, in
  `/tmp/netcurfew/` and `/etc/netcurfew/usage.json`, and are deleted after 14
  days. They can be turned off in Settings.
