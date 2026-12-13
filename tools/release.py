#!/usr/bin/env python3
# Release helper.
#   tools/release.py          check that the version is the same everywhere
#                             and regenerate CHANGELOG.md from releases.json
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
