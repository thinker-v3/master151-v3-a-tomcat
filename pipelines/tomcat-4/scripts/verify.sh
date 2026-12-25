#!/usr/bin/env bash
# 验证 tomcat-4（Flux + Flagger）金丝雀流水线（在 10.20.50.151 上执行）。
# 用法：bash pipelines/tomcat-4/scripts/verify.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"

echo "=== Flux GitOps ==="
flux get sources git -n flux-system || true
flux get kustomizations -n flux-system || true

echo "=== Canary ==="
kubectl -n "$NS" get canary "$NAME" -o custom-columns='NAME:.metadata.name,PHASE:.status.phase,WEIGHT:.status.canaryWeight,ITER:.status.iterations,FAILED:.status.failedChecks,CONDITION:.status.conditions[0].type'

echo "=== Deployments（Flagger 接管后 primary/canary）==="
kubectl -n "$NS" get deploy -o custom-columns='NAME:.metadata.name,DESIRED:.spec.replicas,READY:.status.readyReplicas' | grep -E "^(NAME|$NAME)"

echo "=== Services / Gateway ==="
kubectl -n "$NS" get svc -o wide | grep -E "^(NAME|$NAME)"
kubectl -n "$NS" get svc "$NAME-gateway-istio" -o wide

echo "=== VirtualService 权重 ==="
kubectl -n "$NS" get virtualservice "$NAME" -o jsonpath='{.spec.http[0].route[*].destination.host}{" => "}{.spec.http[0].route[*].weight}{"\n"}' 2>/dev/null || true

echo "=== 入口访问（$URL）==="
for i in $(seq 1 5); do
  curl -fsS --max-time 5 "$URL" | grep -oE '版本</span><span class="v">[^<]+' | sed 's/.*>//' || echo ERR
done | sort | uniq -c

echo "=== 最近 Flagger 事件 ==="
kubectl -n "$NS" get events --sort-by=.lastTimestamp | grep -i "flagger\|$NAME" | tail -12 || true
