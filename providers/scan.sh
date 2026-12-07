#!/usr/bin/env bash
# usage: RATE=100000 ./scan.sh prefixes.txt
set -euo pipefail
in="${1:-prefixes.txt}"
rate="${RATE:-100000}"

sudo masscan -p8000 --rate "$rate" --retries 1 --wait 3 -iL "$in" -oL out.txt
awk '/open/{print $4}' out.txt | sort -u > hits.txt
wc -l hits.txt

httpx -l hits.txt -ports 8000 -title -silent -json -o hits.jsonl
grep -i cairn hits.jsonl
