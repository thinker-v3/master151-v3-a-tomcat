#!/usr/bin/env bash
# 在 10.20.50.151 上执行：tomcat-3（蓝绿 GitOps）Argo CD 侧一次性引导。
# 前置：Gitea 仓库 giteaadmin/master151-v3-a-tomcat 已推送 main（含 pipelines/tomcat-3/manifests）。
# 用法：GITEA_TOKEN=xxx bash argocd/scripts/setup-tomcat-3.sh [仓库根目录]
set -euo pipefail
ROOT="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
GITEA_USER="${GITEA_USER:-giteaadmin}"
: "${GITEA_TOKEN:?请通过环境变量 GITEA_TOKEN 传入 Gitea 访问令牌（不要写进仓库文件）}"
REPO_URL="http://10.20.50.151:30085/giteaadmin/master151-v3-a-tomcat.git"

echo "=== 1. 注册 Gitea 仓库凭据（Secret argocd/repo-gitea）==="
kubectl -n argocd create secret generic repo-gitea \
  --from-literal=type=git \
  --from-literal=url="$REPO_URL" \
  --from-literal=username="$GITEA_USER" \
  --from-literal=password="$GITEA_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl -n argocd label secret repo-gitea argocd.argoproj.io/secret-type=repository --overwrite

echo "=== 2. 创建/更新 Argo CD Application tomcat-3（蓝绿）==="
kubectl apply -f "$ROOT/argocd/applications/tomcat-3.yaml"

echo "=== 3. 等待首次同步 ==="
for i in $(seq 1 60); do
  sync=$(kubectl -n argocd get application tomcat-3 -o jsonpath='{.status.sync.status}' 2>/dev/null || true)
  health=$(kubectl -n argocd get application tomcat-3 -o jsonpath='{.status.health.status}' 2>/dev/null || true)
  echo "  [tomcat-3][$i] sync=$sync health=$health"
  [ "$sync" = "Synced" ] && [ "$health" = "Healthy" ] && break
  sleep 3
done
kubectl -n argocd get application tomcat-3

echo "=== 4. 固定 active / preview 网关 NodePort 并验证入口 ==="
bash "$ROOT/pipelines/tomcat-3/scripts/bootstrap.sh"
