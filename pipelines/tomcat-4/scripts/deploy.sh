#!/usr/bin/env bash
# tomcat-4（Flux + Flagger）GitOps 引导脚本，在 10.20.50.151 上执行。
# 一次性安装 Flux 控制器、复用 Gitea Secret、apply 自管理同步源；
# 之后所有静态清单变更均通过 push 到 Gitea main 由 Flux 自动同步，不再手工 kubectl apply 静态清单。
# 用法：bash pipelines/tomcat-4/scripts/deploy.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"
GW_SVC="$NAME-gateway-istio"

echo "=== 1. 确保 Flux CLI 与控制器已安装 ==="
if ! command -v flux >/dev/null 2>&1; then
  curl -fsSL "https://github.com/fluxcd/flux2/releases/download/${FLUX_VERSION}/flux_${FLUX_VERSION#v}_linux_amd64.tar.gz" \
    | tar -xz -C /usr/local/bin flux
fi
flux version --client=true
flux install --namespace=flux-system

echo "=== 2. 复用 Gitea 凭据（从 argocd/repo-gitea 复制到 flux-system/repo-gitea）==="
kubectl -n argocd get secret repo-gitea -o json | python3 -c '
import sys, json
d = json.load(sys.stdin)["data"]
print(json.dumps({
  "apiVersion": "v1", "kind": "Secret",
  "metadata": {"name": "repo-gitea", "namespace": "flux-system"},
  "type": "Opaque",
  "data": {"username": d["username"], "password": d["password"]}
}))
' | kubectl apply -f -

echo "=== 3. 应用 Flux 自管理同步源（GitRepository + Kustomization）==="
kubectl apply -k "$ROOT/flux/flux-system"

echo "=== 4. 触发首次同步并等待 Flux Kustomization Ready ==="
flux reconcile source git flux-system -n flux-system --timeout=5m || true
flux reconcile kustomization flux-system -n flux-system --with-source --timeout=5m
flux reconcile kustomization "$NAME" -n flux-system --with-source --timeout=5m
flux get kustomizations -n flux-system
flux get sources git -n flux-system

echo "=== 5. 等待 Flagger 初始化（phase=Initialized/Succeeded）==="
for i in $(seq 1 60); do
  phase=$(kubectl -n "$NS" get canary "$NAME" -o jsonpath='{.status.phase}' 2>/dev/null || true)
  echo "  [$i] phase=${phase:-<empty>}"
  case "$phase" in
    Initialized|Succeeded|Progressing) break ;;
  esac
  sleep 3
done

echo "=== 6. 固定网关 NodePort $NODE_PORT（若 Istio 重新分配则恢复）==="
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
if [ "$CUR" != "$NODE_PORT" ]; then
  kubectl -n "$NS" patch svc "$GW_SVC" --type=json \
    -p="[{\"op\":\"replace\",\"path\":\"/spec/ports/$PORT_IDX/nodePort\",\"value\":$NODE_PORT}]"
fi

echo "=== 7. Canary 状态与入口验证（$URL）==="
kubectl -n "$NS" get canary "$NAME"
for i in $(seq 1 10); do
  if curl -fsS --max-time 5 "$URL" | grep -E "版本|Pod"; then break; fi
  echo "等待入口生效（$i/10）..."
  sleep 3
done
