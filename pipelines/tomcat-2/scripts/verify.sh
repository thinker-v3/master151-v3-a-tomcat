#!/usr/bin/env bash
# 验证 tomcat-2 指定环境的自动金丝雀流水线（在 10.20.50.151 上执行）。
# 用法：ENV=dev|test|prod bash pipelines/tomcat-2/scripts/verify.sh [env]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/env.sh" "${1:-}"
echo "=== 环境：$ENV（ns=$NS / 入口 $URL / Argo CD Application=$APP_ARGO）==="
echo "=== Rollout ==="
kubectl -n "$NS" get rollout "$APP" -o wide
kubectl -n "$NS" get rollout "$APP" -o jsonpath='phase={.status.phase} step={.status.currentStepIndex} env={.spec.template.spec.containers[0].env[1].value} ver={.spec.template.spec.containers[0].env[0].value}{"\n"}'

echo "=== VirtualService 权重 ==="
kubectl -n "$NS" get virtualservice "$APP-canary" -o jsonpath='{.spec.http[0].route[*].destination.host}{" => "}{.spec.http[0].route[*].weight}{"\n"}'

echo "=== Gateway ==="
kubectl -n "$NS" get gateway "$APP-gateway" -o wide
kubectl -n "$NS" get svc "$APP-gateway-istio" -o wide

echo "=== 入口访问（$URL）==="
for i in $(seq 1 5); do
  curl -fsS --max-time 5 "$URL" | grep -oE '版本</span><span class="v">[^<]+' | sed 's/.*>//' || echo ERR
done | sort | uniq -c

echo "=== Argo CD Application ==="
kubectl -n argocd get application "$APP_ARGO" -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REV:.status.sync.revision' 2>/dev/null || true

echo "=== 最近 AnalysisRun ==="
kubectl -n "$NS" get analysisrun -o custom-columns='NAME:.metadata.name,PHASE:.status.phase' 2>/dev/null | head -10 || true
