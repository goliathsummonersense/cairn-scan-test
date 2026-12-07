#!/usr/bin/env bash
# usage: GHP=ghp_xxx ./push.sh
# optional: REPO=name PRIVATE=1 RATE=3000
set -euo pipefail

: "${GHP:?export GHP=ghp_...}"
REPO="${REPO:-cairn-scan}"
BRANCH="main"
API="https://api.github.com"

hdr=(-H "Authorization: Bearer $GHP" -H "Accept: application/vnd.github+json")

login=$(curl -sf "${hdr[@]}" "$API/user" | python -c "import sys,json;print(json.load(sys.stdin)['login'])")
echo "token owner: $login"

scopes=$(curl -sf -D - -o /dev/null "${hdr[@]}" "$API/user" | tr -d '\r' | sed -n 's/^x-oauth-scopes:[[:space:]]*//Ip' | tr -d ' ')
echo "scopes: ${scopes:-<none>}"
case ",$scopes," in *,repo,*) ;; *) echo "WARN: no 'repo' scope"; [ "${FORCE:-0}" = 1 ] || exit 1 ;; esac
case ",$scopes," in *,workflow,*) ;; *) echo "WARN: no 'workflow' scope"; [ "${FORCE:-0}" = 1 ] || exit 1 ;; esac

[ -s providers/prefixes.txt ] || (cd providers && ./fetch.sh)

private=false; [ "${PRIVATE:-0}" = 1 ] && private=true
code=$(curl -s -o /tmp/repo.json -w '%{http_code}' -X POST "${hdr[@]}" "$API/user/repos" \
  -d "{\"name\":\"$REPO\",\"private\":$private,\"auto_init\":false}")
[ "$code" = 201 ] || { [ "$code" = 422 ] && echo "repo exists, reusing" || { cat /tmp/repo.json; exit 1; }; }

if [ ! -d .git ]; then git init -q -b "$BRANCH"; fi
git add -A
git -c user.name="$login" -c user.email="$login@users.noreply.github.com" \
    commit -qm "portscan" || true
git push -q "https://x-access-token:$GHP@github.com/$login/$REPO.git" "$BRANCH" --force

code=$(curl -s -o /tmp/run.json -w '%{http_code}' -X POST "${hdr[@]}" \
  "$API/repos/$login/$REPO/actions/workflows/scan.yml/dispatches" \
  -d "{\"ref\":\"$BRANCH\",\"inputs\":{\"rate\":\"${RATE:-3000}\"}}")
[ "$code" = 204 ] || { cat /tmp/run.json; exit 1; }

sleep 5
run=$(curl -sf "${hdr[@]}" "$API/repos/$login/$REPO/actions/runs?per_page=1" \
  | python -c "import sys,json;r=json.load(sys.stdin)['workflow_runs'][0];print(r['html_url'])")
echo "started: $run"
echo "артефакт cairn-panels появится в run после verify"
