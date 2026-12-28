#!/usr/bin/env bash
# 安装 / 重配 Jenkins（在 10.20.50.151 上执行）。
# 用法：bash jenkins/scripts/deploy.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAN="$ROOT/manifests"

GITEA_TOKEN="$(kubectl -n argocd get secret repo-gitea -o jsonpath='{.data.password}' | base64 -d)"
: "${GITEA_TOKEN:?缺少 argocd/repo-gitea 凭据}"

# Jenkins → 151 的专用 SSH 密钥（仅在 151 本机生成，不进 Git）
KEY="/root/.ssh/jenkins_tomcat5_ed25519"
if [ ! -f "$KEY" ]; then
  ssh-keygen -q -t ed25519 -N '' -f "$KEY"
fi
touch /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
grep -qF "$(cat "$KEY.pub")" /root/.ssh/authorized_keys || cat "$KEY.pub" >> /root/.ssh/authorized_keys

echo "=== 1. 创建凭据 Secret jenkins/jenkins-credentials ==="
kubectl create namespace jenkins --dry-run=client -o yaml | kubectl apply -f -
kubectl -n jenkins create secret generic jenkins-credentials \
  --from-literal=admin-password='Jenkins151' \
  --from-literal=gitea-token="$GITEA_TOKEN" \
  --from-file=ssh-private-key="$KEY" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "=== 2. 拷贝初始化 Groovy 到持久化目录 ==="
mkdir -p /root/jenkins-home/init.groovy.d
cp "$ROOT"/init.groovy.d/*.groovy /root/jenkins-home/init.groovy.d/

echo "=== 3. 应用 Jenkins 清单 ==="
kubectl apply -f "$MAN/00-namespace.yaml" -f "$MAN/01-rbac.yaml" -f "$MAN/02-deployment.yaml" -f "$MAN/03-service.yaml"

echo "=== 4. 等待 Jenkins 就绪（首次需下载插件，约 3~6 分钟）==="
kubectl -n jenkins rollout status deploy/jenkins --timeout=600s

echo "=== 5. 状态 ==="
kubectl -n jenkins get pod,svc -o wide
echo "Jenkins: http://10.20.50.151:30099/  (admin / Jenkins151)"
