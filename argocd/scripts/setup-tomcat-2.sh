#!/usr/bin/env bash
# 在 10.20.50.151 上执行：为 GitOps 流水线 tomcat-2 做 Argo CD 侧一次性引导。
# 前置：Gitea 已有仓库 giteaadmin/master151-v3-a-tomcat，且本地已推送 main 分支。
# 用法：
#   GITEA_TOKEN=xxx bash argocd/scripts/setup-tomcat-2.sh [仓库根目录]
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

echo "=== 2. 创建 Argo CD Application tomcat-2 ==="
kubectl apply -f "$ROOT/argocd/applications/tomcat-2.yaml"

echo "=== 3. 等待 Application 完成首次同步 ==="
for i in $(seq 1 60); do
  sync=$(kubectl -n argocd get application tomcat-2 -o jsonpath='{.status.sync.status}' 2>/dev/null || true)
  health=$(kubectl -n argocd get application tomcat-2 -o jsonpath='{.status.health.status}' 2>/dev/null || true)
  echo "  [$i] sync=$sync health=$health"
  [ "$sync" = "Synced" ] && [ "$health" = "Healthy" ] && break
  sleep 3
done
kubectl -n argocd get application tomcat-2

echo "=== 4. 固定网关 NodePort 30089 并验证入口 ==="
bash "$ROOT/pipelines/tomcat-2/scripts/bootstrap.sh"
