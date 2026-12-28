#!/usr/bin/env bash
# tomcat-2（GitOps 模式）：把指定环境的入口网关 Service tomcat-2-gateway-istio 的
# NodePort 一次性固定（Istio 控制器生成的 Service 不归 Argo CD 管），并验证入口。
# 用法：ENV=dev|test|prod bash pipelines/tomcat-2/scripts/bootstrap.sh [env]
#   dev → ns tomcat-2-dev / 30091；test → tomcat-2-test / 30092；prod（默认）→ tomcat-2-prod / 30089
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/env.sh" "${1:-}"
GW_SVC="$APP-gateway-istio"

echo "=== 环境：$ENV（ns=$NS / NodePort=$NODE_PORT / Argo CD Application=$APP_ARGO）==="
echo "=== 1. 等待 Argo CD 同步创建 Gateway 及网关 Service $GW_SVC ==="
for i in $(seq 1 60); do
  kubectl -n "$NS" get svc "$GW_SVC" >/dev/null 2>&1 && break
  sleep 2
done
kubectl -n "$NS" get svc "$GW_SVC" >/dev/null 2>&1 || { echo "未找到 $GW_SVC，请先确认 Argo CD Application $APP_ARGO 已 Synced"; exit 1; }

echo "=== 2. 固定网关 NodePort $NODE_PORT ==="
PORT_IDX=$(kubectl -n "$NS" get svc "$GW_SVC" -o json | python3 -c '
import sys, json
d = json.load(sys.stdin)
ports = d["spec"]["ports"]
print(next(i for i, p in enumerate(ports) if p["port"] == 80))
')
CUR=$(kubectl -n "$NS" get svc "$GW_SVC" -o jsonpath="{.spec.ports[$PORT_IDX].nodePort}")
if [ "$CUR" = "$NODE_PORT" ]; then
  echo "NodePort 已是 $NODE_PORT，无需修改"
else
  kubectl -n "$NS" patch svc "$GW_SVC" --type=json \
    -p="[{\"op\":\"replace\",\"path\":\"/spec/ports/$PORT_IDX/nodePort\",\"value\":$NODE_PORT}]"
fi

echo "=== 3. Argo CD 应用状态 ==="
kubectl -n argocd get application "$APP_ARGO" -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REV:.status.sync.revision'
echo "=== 4. 入口访问（$URL）==="
for i in $(seq 1 10); do
  if curl -fsS --max-time 5 "$URL" | grep -E "Version:|Build:"; then break; fi
  echo "等待入口生效（$i/10）..."
  sleep 3
done
