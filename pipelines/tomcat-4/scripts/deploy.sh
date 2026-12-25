#!/usr/bin/env bash
# Flagger 金丝雀流水线部署/发布脚本（脚本/kubectl 模式，在 10.20.50.151 上执行）。
# 首次：apply 全部清单 → 等待 Flagger 初始化 → 固定网关 NodePort 30093 → 验证入口。
# 发布：改 manifests/02-deployment.yaml 的 APP_VERSION 后重跑本脚本，Flagger 自动金丝雀。
# 用法：bash pipelines/tomcat-4/scripts/deploy.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"
GW_SVC="$NAME-gateway-istio"

echo "=== 1. 应用清单（00 ~ 05）==="
for f in "$ROOT"/manifests/*.yaml; do
  kubectl apply -f "$f"
done

echo "=== 2. 等待 Flagger 把 Canary 初始化（phase=Initialized）==="
for i in $(seq 1 60); do
  phase=$(kubectl -n "$NS" get canary "$NAME" -o jsonpath='{.status.phase}' 2>/dev/null || true)
  echo "  [$i] phase=${phase:-<empty>}"
  [ "$phase" = "Initialized" ] || [ "$phase" = "Succeeded" ] && break
  sleep 3
done
phase=$(kubectl -n "$NS" get canary "$NAME" -o jsonpath='{.status.phase}' 2>/dev/null || true)
[ "$phase" = "Initialized" ] || [ "$phase" = "Succeeded" ] || [ "$phase" = "Progressing" ] || { echo "Canary 未初始化，查看 kubectl -n $NS describe canary $NAME"; exit 1; }

echo "=== 3. 固定网关 NodePort $NODE_PORT ==="
for i in $(seq 1 30); do
  kubectl -n "$NS" get svc "$GW_SVC" >/dev/null 2>&1 && break
  sleep 2
done
kubectl -n "$NS" get svc "$GW_SVC" >/dev/null 2>&1 || { echo "未找到 $GW_SVC"; exit 1; }
PORT_IDX=$(kubectl -n "$NS" get svc "$GW_SVC" -o json | python3 -c '
import sys, json
d = json.load(sys.stdin)
print(next(i for i, p in enumerate(d["spec"]["ports"]) if p["port"] == 80))
')
CUR=$(kubectl -n "$NS" get svc "$GW_SVC" -o jsonpath="{.spec.ports[$PORT_IDX].nodePort}")
if [ "$CUR" = "$NODE_PORT" ]; then
  echo "NodePort 已是 $NODE_PORT"
else
  kubectl -n "$NS" patch svc "$GW_SVC" --type=json \
    -p="[{\"op\":\"replace\",\"path\":\"/spec/ports/$PORT_IDX/nodePort\",\"value\":$NODE_PORT}]"
fi

echo "=== 4. Canary 状态与入口验证（$URL）==="
kubectl -n "$NS" get canary "$NAME"
for i in $(seq 1 10); do
  if curl -fsS --max-time 5 "$URL" | grep -E "版本|Pod"; then break; fi
  echo "等待入口生效（$i/10）..."
  sleep 3
done
