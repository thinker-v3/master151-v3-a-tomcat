#!/usr/bin/env bash
# 部署 / 重配 <pipeline> 自动金丝雀流水线（在 10.20.50.151 上执行）。
# 前置：集群已安装 Argo Rollouts 控制器（bash argo-rollouts/scripts/deploy.sh）。
# 用法：bash pipelines/<name>/scripts/deploy.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"
MAN="$ROOT/manifests"
GW_SVC="$NAME-gateway-istio"

command -v kubectl-argo-rollouts >/dev/null 2>&1 || { echo "缺少 kubectl-argo-rollouts 插件，请先执行 argo-rollouts/scripts/deploy.sh"; exit 1; }

echo "=== 1. 应用基础清单 $NAME（NS=$NS, NodePort=$NODE_PORT）==="
kubectl apply \
  -f "$MAN/00-namespace.yaml" \
  -f "$MAN/01-configmap.yaml" \
  -f "$MAN/03-service.yaml" \
  -f "$MAN/04-canary-services.yaml" \
  -f "$MAN/05-gateway.yaml" \
  -f "$MAN/06-virtualservice.yaml" \
  -f "$MAN/08-analysis-template.yaml"

echo "=== 2. 应用 Rollout（$NAME）==="
kubectl apply -f "$MAN/07-rollout.yaml"
kubectl argo rollouts status "$NAME" -n "$NS" --timeout=300s || true

echo "=== 3. 清理同名旧 Deployment（如存在）==="
kubectl -n "$NS" delete deploy "$NAME" --ignore-not-found

echo "=== 4. 固定入口网关 NodePort $NODE_PORT ==="
for i in $(seq 1 30); do
  kubectl -n "$NS" get svc "$GW_SVC" >/dev/null 2>&1 && break
  sleep 2
done
PORT_IDX=$(kubectl -n "$NS" get svc "$GW_SVC" -o json | python3 -c '
import sys, json
d = json.load(sys.stdin)
ports = d["spec"]["ports"]
print(next(i for i, p in enumerate(ports) if p["port"] == 80))
')
kubectl -n "$NS" patch svc "$GW_SVC" --type=json \
  -p="[{\"op\":\"replace\",\"path\":\"/spec/ports/$PORT_IDX/nodePort\",\"value\":$NODE_PORT}]"

echo "=== 5. 状态 ==="
kubectl -n "$NS" get rollout,svc,virtualservice,gateway -o wide
kubectl -n "$NS" get virtualservice "$NAME-canary" -o jsonpath='{.spec.http[0].route[*].destination.host}{" => "}{.spec.http[0].route[*].weight}{"\n"}'

echo "=== 6. 访问验证（$URL）==="
for i in $(seq 1 10); do
  if curl -fsS --max-time 5 "$URL" | grep -E "版本|Pod"; then break; fi
  echo "等待入口生效（$i/10）..."
  sleep 3
done
