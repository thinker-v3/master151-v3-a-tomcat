#!/usr/bin/env bash
# Tomcat-1 从 Deployment 切换到 Argo Rollouts 自动金丝雀（在 master151-v3 上执行）。
# 顺序：stable/canary Service + Gateway/HTTPRoute(100/0) + AnalysisTemplate
#       → Rollout → 等待 Healthy → 删除旧 Deployment → 固定网关 NodePort 30088。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MAN="${MAN:-/root/tomcat-1-canary/manifests}"
[ -d "$ROOT/manifests" ] && [ -f "$ROOT/manifests/07-rollout.yaml" ] && MAN="$ROOT/manifests"
NS=tomcat-1
GW_SVC=tomcat-1-gateway-istio

mkdir -p /root/tomcat-1-canary/manifests
if [ "$MAN" != "/root/tomcat-1-canary/manifests" ]; then
  install -m 0644 "$MAN"/*.yaml /root/tomcat-1-canary/manifests/
fi

echo "=== 1. 应用基础清单、金丝雀 Service、Gateway/VirtualService、AnalysisTemplate ==="
kubectl apply -f /root/tomcat-1-canary/manifests/00-namespace.yaml \
              -f /root/tomcat-1-canary/manifests/01-configmap.yaml \
              -f /root/tomcat-1-canary/manifests/03-service.yaml \
              -f /root/tomcat-1-canary/manifests/04-canary-services.yaml \
              -f /root/tomcat-1-canary/manifests/05-gateway.yaml \
              -f /root/tomcat-1-canary/manifests/06-virtualservice.yaml \
              -f /root/tomcat-1-canary/manifests/08-analysis-template.yaml

echo "=== 2. 应用 Rollout（替代 Deployment）==="
kubectl apply -f /root/tomcat-1-canary/manifests/07-rollout.yaml
kubectl argo rollouts status tomcat-1 -n "$NS" --timeout=300s || true

echo "=== 3. 删除旧 Deployment ==="
kubectl -n "$NS" delete deploy tomcat-1 --ignore-not-found

echo "=== 4. 固定入口网关 NodePort 30088 ==="
kubectl -n "$NS" wait --for=condition=Available "svc/$GW_SVC" --timeout=30s 2>/dev/null || true
kubectl -n "$NS" get svc "$GW_SVC" -o json | python3 -c '
import sys, json
d = json.load(sys.stdin)
ports = d["spec"]["ports"]
idx = next(i for i, p in enumerate(ports) if p["port"] == 80)
print(idx)
' > /tmp/tomcat-1-gw-port-idx
PORT_IDX=$(cat /tmp/tomcat-1-gw-port-idx)
kubectl -n "$NS" patch svc "$GW_SVC" --type=json \
  -p="[{\"op\":\"replace\",\"path\":\"/spec/ports/$PORT_IDX/nodePort\",\"value\":30088}]"

echo "=== 5. 状态 ==="
kubectl -n "$NS" get rollout,svc,virtualservice,gateway -o wide
kubectl -n "$NS" get virtualservice tomcat-1-canary -o jsonpath='{.spec.http[0].route[*].destination.host}{" => "}{.spec.http[0].route[*].weight}{"\n"}'
echo "=== 访问验证 ==="
curl -fsS --max-time 10 http://10.20.50.151:30088/ | grep -E "版本|Pod" || true
