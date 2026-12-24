#!/usr/bin/env bash
# 验证 <pipeline> 自动金丝雀流水线（在 10.20.50.151 上执行）。
# 用法：bash pipelines/<name>/scripts/verify.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"

echo "=== Rollout ==="
kubectl -n "$NS" get rollout "$NAME" -o wide
kubectl -n "$NS" get rollout "$NAME" -o jsonpath='phase={.status.phase} step={.status.currentStepIndex} ver={.spec.template.spec.containers[0].env[0].value}{"\n"}'

echo "=== VirtualService 权重 ==="
kubectl -n "$NS" get virtualservice "$NAME-canary" -o jsonpath='{.spec.http[0].route[*].destination.host}{" => "}{.spec.http[0].route[*].weight}{"\n"}'

echo "=== Gateway ==="
kubectl -n "$NS" get gateway "$NAME-gateway" -o wide
kubectl -n "$NS" get svc "$NAME-gateway-istio" -o wide

echo "=== 入口访问（$URL）==="
for i in $(seq 1 5); do
  curl -fsS --max-time 5 "$URL" | grep -oE '版本</span><span class="v">[^<]+' | sed 's/.*>//' || echo ERR
done | sort | uniq -c

echo "=== 最近 AnalysisRun ==="
kubectl -n "$NS" get analysisrun -o custom-columns='NAME:.metadata.name,PHASE:.status.phase' 2>/dev/null | head -10 || true
