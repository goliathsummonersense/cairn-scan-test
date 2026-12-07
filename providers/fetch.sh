#!/usr/bin/env bash
# usage: ./fetch.sh [asns-file]   -> prefixes.txt (IPv4, dedup)
set -euo pipefail
list="${1:-asns.txt}"

: > prefixes.tmp
while read -r name asn; do
  case "$name" in ''|\#*) continue ;; esac
  curl -sf "https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS$asn" \
  | python -c "
import sys,json
for p in json.load(sys.stdin)['data']['prefixes']:
    if ':' not in p['prefix']: print(p['prefix'])
" >> prefixes.tmp
  printf '%s AS%s\n' "$name" "$asn" >&2
done < "$list"

sort -u prefixes.tmp | grep -v '^$' > prefixes.txt
rm -f prefixes.tmp
python -c "
import sys
n=sum(2**(32-int(l.split('/')[1])) for l in open('prefixes.txt'))
print(f'{len(open(\"prefixes.txt\").readlines())} prefixes, {n:,} IPv4', file=sys.stderr)
"
