#!/bin/bash
# Re-downloads trade stats/items and base types for both games. Everything is downloaded and checked first, so a
# failure (the trade site sometimes refuses servers) leaves Data/ untouched.
set -euo pipefail
cd "$(dirname "$0")/.."
UA="PoEPriceCheck/0.1 (macOS; personal OCR price-check overlay)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp -R Data "$TMP/Data"

for e in stats items; do
  curl -fsS --retry 2 -A "$UA" -o "$TMP/Data/poe2/$e.json" "https://www.pathofexile.com/api/trade2/data/$e"
  curl -fsS --retry 2 -A "$UA" -o "$TMP/Data/poe1/$e.json" "https://www.pathofexile.com/api/trade/data/$e"
done
curl -fsS --retry 2 -o "$TMP/base2.json" https://repoe-fork.github.io/poe2/base_items.min.json
curl -fsS --retry 2 -o "$TMP/base1.json" https://repoe-fork.github.io/base_items.min.json
for f in "$TMP"/Data/poe?/stats.json "$TMP"/Data/poe?/items.json; do
  python3 -I -c 'import json,sys; assert sum(len(g["entries"]) for g in json.load(open(sys.argv[1]))["result"]) > 1000, sys.argv[1]' "$f"
done
python3 -I tools/trim_stats.py "$TMP/Data/poe1/stats.json"
python3 -I tools/gen_base_items.py "$TMP/base2.json" "$TMP/Data/poe2" poe2
python3 -I tools/gen_base_items.py "$TMP/base1.json" "$TMP/Data/poe1" poe1
cp -R "$TMP/Data/." Data/
echo "Data refreshed"
