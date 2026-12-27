#!/usr/bin/env bash
# tomcat-3（蓝绿 GitOps）：一次性固定 active / preview 两个入口网关 Service 的 NodePort。
# Istio 控制器生成的 Service 不归 Argo CD 管；NodePort 声明在 pipeline.env 中，
# 若与现网占用冲突则中止并提示修改 Git 中的 PREVIEW_NODE_PORT。
# 用法：bash pipelines/tomcat-3/scripts/bootstrap.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"

fix_nodeport() {
  local svc="$1" port="$2" url="$3"
  echo "=== 固定 $svc -> NodePort $port ==="
  for i in $(seq 1 60); do
    kubectl -n "$NS" get svc "$svc" >/dev/null 2>&1 && break
    sleep 2
  done
  kubectl -n "$NS" get svc "$svc" >/dev/null 2>&1 || { echo "未找到 $svc，请确认 Argo CD Application $NAME 已 Synced"; exit 1; }

  # 端口冲突检查（排除本 Service 自身）
  local owner
  owner=$(kubectl get svc -A -o json | python3 -c '
import sys, json
d = json.load(sys.stdin); port = '"$port"'; self_ns = "'"$NS"'"; self_name = "'"$svc"'"
for item in d["items"]:
    if item["metadata"]["namespace"] == self_ns and item["metadata"]["name"] == self_name:
        continue
    for p in item["spec"].get("ports", []):
        if p.get("nodePort") == port:
            print(item["metadata"]["namespace"] + "/" + item["metadata"]["name"])
            sys.exit(0)
')
  if [ -n "$owner" ]; then
    echo "ERROR: NodePort $port 已被 $owner 占用，请修改 pipeline.env 并推送后重试" >&2
    exit 1
  fi

  local idx cur
  idx=$(kubectl -n "$NS" get svc "$svc" -o json | python3 -c '
import sys, json
d = json.load(sys.stdin)
print(next(i for i, p in enumerate(d["spec"]["ports"]) if p["port"] == 80))
')
  cur=$(kubectl -n "$NS" get svc "$svc" -o jsonpath="{.spec.ports[$idx].nodePort}")
  if [ "$cur" = "$port" ]; then
    echo "NodePort 已是 $port，无需修改"
  else
    kubectl -n "$NS" patch svc "$svc" --type=json \
      -p="[{\"op\":\"replace\",\"path\":\"/spec/ports/$idx/nodePort\",\"value\":$port}]"
  fi
  echo "入口：$url"
}

echo "=== 1. 等待 Argo CD 同步创建两套入口网关 ==="
fix_nodeport "$NAME-gateway-istio" "$NODE_PORT" "$URL"
fix_nodeport "$NAME-preview-gateway-istio" "$PREVIEW_NODE_PORT" "$PREVIEW_URL"

echo "=== 2. Argo CD 应用状态 ==="
kubectl -n argocd get application "$NAME" -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REV:.status.sync.revision'

echo "=== 3. 入口访问 ==="
curl -fsS --max-time 5 "$URL" | grep -E '版本|策略' || echo "active 入口尚未就绪"
curl -fsS --max-time 5 "$PREVIEW_URL" | grep -E '版本|策略' || echo "preview 入口尚未就绪"
