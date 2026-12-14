#!/usr/bin/env python3
# Release helper.
#   tools/release.py          check that the version is the same everywhere
#                             and regenerate CHANGELOG.md from releases.json
#   tools/release.py --notes vX.Y.Z   print GitHub release notes (checks the tag)
# The single source of release notes is
# htdocs/luci-static/resources/netcurfew/releases.json (also shown in LuCI).
# To release: add an entry on top of releases.json, bump PKG_VERSION in the
# Makefile and VERSION in core.uc, run this script, commit, tag vX.Y.Z.
import json, os, re, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
rel = json.load(open(root + '/htdocs/luci-static/resources/netcurfew/releases.json', encoding='utf-8'))['releases']
mk = re.search(r'^PKG_VERSION:=(\S+)', open(root + '/Makefile').read(), re.M).group(1)
uc = re.search(r"^export const VERSION = '([^']+)';", open(root + '/root/usr/share/ucode/netcurfew/core.uc').read(), re.M).group(1)
top = rel[0]['version']

if not (mk == uc == top):
    sys.exit(f'version mismatch: Makefile {mk}, core.uc {uc}, releases.json {top}')

if len(sys.argv) == 3 and sys.argv[1] == '--notes':
    tag = sys.argv[2]
    if tag != 'v' + top:
        sys.exit(f'tag {tag} does not match version {top}')
    r = rel[0]
    print('\n'.join(f'- {n}' for n in r['notes']['en']))
    print('\n<details><summary>По-русски</summary>\n')
    print('\n'.join(f'- {n}' for n in r['notes']['ru']))
    print('\n</details>\n')
    print('''## Install

**From the signed package feed (recommended)** — the installer adds the feed and its public key, then installs the packages; later updates come with the package manager:

```sh
wget -qO- https://netcurfew.proskurnin.com/install.sh | sh
```

Update later: `apk update && apk upgrade luci-app-netcurfew luci-i18n-netcurfew-ru` (OpenWrt 25.12+) or `opkg update && opkg upgrade luci-app-netcurfew luci-i18n-netcurfew-ru` (23.05 / 24.10).

**Or by hand from the files below** (architecture-independent, `all`). OpenWrt 25.12 and newer: copy both `.apk` files to `/tmp`, then
`apk add --allow-untrusted /tmp/luci-app-netcurfew-*.apk /tmp/luci-i18n-netcurfew-ru-*.apk`.
OpenWrt 23.05 / 24.10: copy both `.ipk` files to `/tmp`, then
`opkg install /tmp/luci-app-netcurfew_*.ipk /tmp/luci-i18n-netcurfew-ru_*.ipk`.
The Russian package is optional. Check the files against `SHA256SUMS`.

Then open LuCI → Services → NetCurfew. Filtering is off until you enable it in Settings.''')
    sys.exit(0)

out = ['# Changelog', '', 'Generated from `htdocs/luci-static/resources/netcurfew/releases.json` by `tools/release.py`.', '']
for r in rel:
    out.append(f"## {r['version']} — {r['date']}")
    out.append('')
    out += [f'- {n}' for n in r['notes']['en']]
    out.append('')
    out.append('<details><summary>По-русски</summary>')
    out.append('')
    out += [f'- {n}' for n in r['notes']['ru']]
    out.append('')
    out.append('</details>')
    out.append('')
open(root + '/CHANGELOG.md', 'w', encoding='utf-8').write('\n'.join(out))
print(f'version {top} OK, CHANGELOG.md written ({len(rel)} releases)')
