#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Fails if a translation is missing or empty, or the .po has strings the
# template no longer has.  usage: tools/check-po.py po/ru/netcurfew.po po/templates/netcurfew.pot
import re, sys

def parse(p):
    return {m.group(1): m.group(2) for m in re.finditer(r'msgid "((?:[^"\\]|\\.)*)"\nmsgstr "((?:[^"\\]|\\.)*)"', open(p, encoding='utf-8').read())}

po, pot = parse(sys.argv[1]), parse(sys.argv[2])
missing = [k for k in pot if k and not po.get(k)]
extra = [k for k in po if k and k not in pot]
for k in missing: print('missing translation:', k)
for k in extra: print('not in template:', k)
sys.exit(1 if missing or extra else 0)
