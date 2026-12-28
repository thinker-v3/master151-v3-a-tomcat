#!/usr/bin/env bash
# 标准镜像发布：由 app/index.jsp + app/Dockerfile 构建 OCI 镜像并推送到内网 Gitea Registry。
# 在 151 上执行（token 从集群 Secret 临时读取，不落盘）：
#   export GITEA_TOKEN=$(kubectl -n argocd get secret repo-gitea -o jsonpath='{.data.password}' | base64 -d)
#   bash pipelines/tomcat-2/scripts/build-image.sh v3
set -euo pipefail
TAG="${1:?usage: build-image.sh <tag>}"
: "${GITEA_TOKEN:?need GITEA_TOKEN}"
BASE_IMAGE="${BASE_IMAGE:-docker.m.daocloud.io/library/tomcat:10.1-jdk21-temurin}"
REGISTRY="${REGISTRY:-10.20.50.151:30085/giteaadmin/tomcat-images}"
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/../app/index.jsp"
WORK="/tmp/tomcat-2-image-build"
mkdir -p "$WORK"

ctr -n k8s.io images export "$WORK/base.tar" "$BASE_IMAGE"
/usr/bin/python3 "$HERE/build-oci.py" --base "$WORK/base.tar" --jsp "$APP" \
  --out "$WORK/image.tar" --ref "$REGISTRY:tomcat-2-$TAG"
ctr -n k8s.io images import "$WORK/image.tar"
ctr -n k8s.io images push --plain-http --platform linux/amd64 \
  -u "giteaadmin:$GITEA_TOKEN" "$REGISTRY:tomcat-2-$TAG" 2>&1 | sed "s/$GITEA_TOKEN/***/g"
echo "pushed $REGISTRY:tomcat-2-$TAG"
