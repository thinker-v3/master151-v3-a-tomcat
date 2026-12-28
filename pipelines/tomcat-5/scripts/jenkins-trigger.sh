#!/usr/bin/env bash
# 通过 Jenkins API 触发 tomcat-5-canary 并等待构建结束（在 151 上执行）。
# 用法：bash pipelines/tomcat-5/scripts/jenkins-trigger.sh [vN] [deploy|rollback|status]
# 也可直接在 Jenkins Web 控制台 http://10.20.50.151:30099/job/tomcat-5-canary/ 点击“立即构建”。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"

VER="${1:-v2}"
ACTION="${2:-deploy}"
JENKINS_USER="${JENKINS_USER:-admin}"
JENKINS_PASS="${JENKINS_PASS:-Jenkins151}"
BASE="${JENKINS_URL%/}"
AUTH=(-u "${JENKINS_USER}:${JENKINS_PASS}")

COOKIE="$(mktemp /tmp/jenkins-crumb.XXXXXX)"
trap 'rm -f "$COOKIE"' EXIT
CRUMB="$(curl -fsS -c "$COOKIE" "${AUTH[@]}" "${BASE}/crumbIssuer/api/json" \
  | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["crumbRequestField"]+":"+d["crumb"])')"

BEFORE="$(curl -fsS -g "${AUTH[@]}" "${BASE}/job/${JENKINS_JOB}/api/json?tree=lastBuild[number]" \
  | python3 -c 'import sys,json; d=json.load(sys.stdin); print((d.get("lastBuild") or {}).get("number",0))')"

curl -fsS -b "$COOKIE" "${AUTH[@]}" -H "$CRUMB" -X POST \
  --data-urlencode "APP_VERSION=${VER}" \
  --data-urlencode "ACTION=${ACTION}" \
  --data-urlencode "TRAFFIC=true" \
  "${BASE}/job/${JENKINS_JOB}/buildWithParameters" >/dev/null
echo "已触发 ${JENKINS_JOB} #$((BEFORE+1))（APP_VERSION=${VER}, ACTION=${ACTION}）"

for i in $(seq 1 180); do
  INFO="$(curl -fsS -g "${AUTH[@]}" \
    "${BASE}/job/${JENKINS_JOB}/api/json?tree=lastBuild[number,building,result,url]")"
  read -r NUM BUILDING RESULT BURL <<< "$(echo "$INFO" | python3 -c '
import sys, json
b = json.load(sys.stdin).get("lastBuild") or {}
print(b.get("number", 0), str(b.get("building", False)).lower(), b.get("result") or "-", b.get("url") or "-")
')"
  if [ "$NUM" -gt "$BEFORE" ] && [ "$BUILDING" = "false" ]; then
    echo "构建 #${NUM} 结束：${RESULT} · ${BURL}"
    [ "$RESULT" = "SUCCESS" ]
    exit $?
  fi
  sleep 2
done
echo "等待构建超时" >&2
exit 1
