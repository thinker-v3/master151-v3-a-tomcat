#!/usr/bin/env bash
# 验证 tomcat-3 蓝绿发布流水线（在 10.20.50.151 上执行）。
# 用法：bash pipelines/tomcat-3/scripts/verify.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"

echo "=== Rollout（$NAME）==="
kubectl -n "$NS" get rollout "$NAME" -o jsonpath='phase={.status.phase} ver={.spec.template.spec.containers[0].env[0].value}{"\n"}'
echo "=== active / preview Service selector ==="
kubectl -n "$NS" get svc "$NAME-active" "$NAME-preview" -o custom-columns='NAME:.metadata.name,HASH:.spec.selector.rollouts-pod-template-hash'
echo "=== VirtualService ==="
kubectl -n "$NS" get virtualservice "$NAME-active" "$NAME-preview" \
  -o jsonpath='{range .items[*]}{.metadata.name}{" -> "}{.spec.http[0].route[0].destination.host}{"\n"}{end}'
echo "=== 两套网关 Service ==="
kubectl -n "$NS" get svc "$NAME-gateway-istio" "$NAME-preview-gateway-istio" -o wide
echo "=== active 入口（$URL）==="
curl -fsS --max-time 5 "$URL" | grep -oE '版本</span><span class="v">[^<]+' | sed 's/.*>//'
echo "=== preview 入口（$PREVIEW_URL）==="
curl -fsS --max-time 5 "$PREVIEW_URL" | grep -oE '版本</span><span class="v">[^<]+' | sed 's/.*>//' || true
echo "=== Argo CD Application ==="
kubectl -n argocd get application "$NAME" -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REV:.status.sync.revision'
echo "=== AnalysisRun（切流前门禁）==="
kubectl -n "$NS" get analysisrun -o custom-columns='NAME:.metadata.name,PHASE:.status.phase' 2>/dev/null | head -10 || true
