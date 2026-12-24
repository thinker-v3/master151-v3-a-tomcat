#!/usr/bin/env bash
# 在 master151-v3 上安装 Argo Rollouts v1.8.3 控制器与 kubectl 插件。
set -euo pipefail
PROXY="${PROXY:-http://10.20.50.4:10809}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/manifests/rollouts-1.8.3.yaml"

export http_proxy="$PROXY" https_proxy="$PROXY" \
  no_proxy=127.0.0.1,localhost,10.20.50.0/16,10.96.0.0/12,.svc,.cluster.local

mkdir -p /root/argo-manifests
install -m 0644 "$MANIFEST" /root/argo-manifests/rollouts-1.8.3.yaml

echo "=== 创建 argo-rollouts 命名空间 ==="
kubectl create namespace argo-rollouts --dry-run=client -o yaml | kubectl apply -f -

echo "=== 部署 Argo Rollouts 控制器 ==="
kubectl apply --server-side -n argo-rollouts -f /root/argo-manifests/rollouts-1.8.3.yaml
kubectl -n argo-rollouts rollout status deploy/argo-rollouts --timeout=300s

echo "=== 安装 kubectl 插件 ==="
if ! command -v kubectl-argo-rollouts >/dev/null 2>&1; then
  curl -fsSL --retry 2 --max-time 240 -o /tmp/kubectl-argo-rollouts \
    https://github.com/argoproj/argo-rollouts/releases/download/v1.8.3/kubectl-argo-rollouts-linux-amd64
  install -m 0755 /tmp/kubectl-argo-rollouts /usr/local/bin/kubectl-argo-rollouts
fi
kubectl argo rollouts version --short
