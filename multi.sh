#!/usr/bin/env bash
# usage: ./multi.sh
# tokens.txt — по одному ghp_ на строку
# MODE=proxy + proxies.txt (socks5 ip:port) для скана через прокси
# PER_ACCOUNT=6 (сколько job на аккаунт), TOTAL — всего шардов (по умолчанию PER_ACCOUNT * кол-во токенов)
set -euo pipefail

API="https://api.github.com"
MODE="${MODE:-direct}"
PER="${PER_ACCOUNT:-6}"
TOKENS_FILE="${TOKENS_FILE:-tokens.txt}"
[ -s "$TOKENS_FILE" ] || { echo "нет $TOKENS_FILE"; exit 1; }
[ -s providers/prefixes.txt ] || (cd providers && ./fetch.sh)

mapfile -t TOK < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$TOKENS_FILE")
N=${#TOK[@]}
TOTAL="${TOTAL:-$((N * PER))}"

proxies_b64=""
if [ "$MODE" = proxy ]; then
  [ -s proxies.txt ] || { echo "MODE=proxy, но нет proxies.txt"; exit 1; }
  proxies_b64=$(base64 -w0 proxies.txt)
fi

declare -a SHARDS
for ((i = 0; i < TOTAL; i++)); do SHARDS[i % N]+="$i,"; done

runs=()
for i in "${!TOK[@]}"; do
  tok="${TOK[$i]}"
  hdr=(-H "Authorization: Bearer $tok" -H "Accept: application/vnd.github+json")
  login=$(curl -sf "${hdr[@]}" "$API/user" | python -c "import sys,json;print(json.load(sys.stdin)['login'])") || { echo "токен $((i+1)) мёртв"; continue; }
  repo="cairn-scan-$((i+1))"
  shards="[${SHARDS[$i]%,}]"
  echo "аккаунт $login -> $repo, шарды $shards"

  code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "${hdr[@]}" "$API/user/repos" \
    -d "{\"name\":\"$repo\",\"private\":false}")
  case "$code" in 201|422) ;; *) echo "repo: HTTP $code"; continue ;; esac

  [ -d .git ] || git init -q -b main
  git add -A
  git -c user.name="$login" -c user.email="$login@users.noreply.github.com" commit -qm "scan" || true
  git push -q "https://x-access-token:$tok@github.com/$login/$repo.git" main --force

  code=$(curl -s -o /tmp/run.json -w '%{http_code}' -X POST "${hdr[@]}" \
    "$API/repos/$login/$repo/actions/workflows/scan.yml/dispatches" \
    -d "{\"ref\":\"main\",\"inputs\":{\"rate\":\"${RATE:-8000}\",\"total_shards\":\"$TOTAL\",\"shards\":\"$shards\",\"mode\":\"$MODE\",\"proxies_b64\":\"$proxies_b64\"}}")
  if [ "$code" != 204 ]; then echo "dispatch: HTTP $code"; cat /tmp/run.json; continue; fi
  sleep 3
  rid=$(curl -sf "${hdr[@]}" "$API/repos/$login/$repo/actions/runs?per_page=1" \
    | python -c "import sys,json;print(json.load(sys.stdin)['workflow_runs'][0]['id'])")
  runs+=("$tok|$login/$repo/$rid")
  echo "  запущено: https://github.com/$login/$repo/actions/runs/$rid"
done

[ ${#runs[@]} -gt 0 ] || { echo "ни один запуск не стартовал"; exit 1; }

echo "жду завершения ${#runs[@]} прогонов (это долго)…"
for r in "${runs[@]}"; do
  tk=${r%%|*}; rest=${r#*|}; login=${rest%%/*}; rest=${rest#*/}; repo=${rest%%/*}; rid=${rest##*/}
  while :; do
    st=$(curl -sf -H "Authorization: Bearer $tk" "$API/repos/$login/$repo/actions/runs/$rid" \
      | python -c "import sys,json;print(json.load(sys.stdin)['status'])" 2>/dev/null || echo unknown)
    [ "$st" = completed ] && break
    sleep 45
  done
  echo "завершён $login/$repo/$rid"
done

echo "собираю артефакты в collected/"
mkdir -p collected
for r in "${runs[@]}"; do
  tk=${r%%|*}; rest=${r#*|}; login=${rest%%/*}; rest=${rest#*/}; repo=${rest%%/*}; rid=${rest##*/}
  aid=$(curl -sf -H "Authorization: Bearer $tk" "$API/repos/$login/$repo/actions/runs/$rid/artifacts" \
    | python -c "import sys,json;a=json.load(sys.stdin)['artifacts'];print(next((x['id'] for x in a if x['name']=='cairn-panels'),''))")
  [ -n "$aid" ] || { echo "нет артефакта у $r"; continue; }
  curl -sfL -H "Authorization: Bearer $tk" "$API/repos/$login/$repo/actions/artifacts/$aid/zip" -o "collected/$repo.zip"
done
python - <<'PY'
import glob,zipfile
allhits=set(); cairn=set()
for z in glob.glob('collected/*.zip'):
    with zipfile.ZipFile(z) as f:
        cairn.update(f.read('cairn.txt').decode().split())
        allhits.update(f.read('hits.txt').decode().split())
open('collected/cairn.txt','w').write('\n'.join(sorted(cairn)))
open('collected/hits.txt','w').write('\n'.join(sorted(allhits)))
print(f'hits {len(allhits)}, cairn {len(cairn)}')
PY
