#!/usr/bin/env bash
# 不可变标准镜像发布：由 app/index.jsp + app/Dockerfile 构建 OCI 镜像并推送到内网 Gitea Registry。
# 镜像 tag 统一为 <app>-<git-short-sha>（每次 Git 提交唯一，不覆盖已有 tag）；
# 人类可读版本由 APP_VERSION=vN 单独承载，二者通过 OCI Label 关联。
# 在 151 上执行（token 从集群 Secret 临时读取，不落盘）：
#   export GITEA_TOKEN=$(kubectl -n argocd get secret repo-gitea -o jsonpath='{.data.password}' | base64 -d)
#   bash pipelines/tomcat-2/scripts/build-image.sh [commit_sha] [app_version]
# 不传 commit_sha 时自动取自 Gitea main 分支最新提交。
set -euo pipefail
COMMIT_ARG="${1:-}"
APP_VERSION="${2:-v4}"
: "${GITEA_TOKEN:?need GITEA_TOKEN}"
BASE_IMAGE="${BASE_IMAGE:-docker.m.daocloud.io/library/tomcat:10.1-jdk21-temurin}"
REGISTRY="${REGISTRY:-10.20.50.151:30085/giteaadmin/tomcat-images}"
REGISTRY_HOST="${REGISTRY%%/*}"
REPO="${REGISTRY#*/}"
API_REPO="giteaadmin/master151-v3-a-tomcat"
APP="tomcat-2"
HERE="$(cd "$(dirname "$0")" && pwd)"
JSP="$HERE/../app/index.jsp"
WORK="/tmp/tomcat-2-image-build"
mkdir -p "$WORK"

if [ -n "$COMMIT_ARG" ]; then
  COMMIT="$COMMIT_ARG"
else
  COMMIT=$(curl -fsS --max-time 10 -u "giteaadmin:$GITEA_TOKEN" \
    "http://${REGISTRY_HOST}/api/v1/repos/${API_REPO}/commits?limit=1" \
    | /usr/bin/python3 -c 'import sys, json; print(json.load(sys.stdin)[0]["sha"][:8])')
fi
TAG="${APP}-${COMMIT}"
REF="${REGISTRY}:${TAG}"

# 不可变保证：tag 已存在直接拒绝，避免同名覆盖导致镜像内容漂移
if curl -fsSI --max-time 8 -u "giteaadmin:$GITEA_TOKEN" \
  -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
  "http://${REGISTRY_HOST}/v2/${REPO}/manifests/${TAG}" >/dev/null 2>&1; then
  echo "镜像 tag 已存在，拒绝覆盖：$REF" >&2
  exit 1
fi

ctr -n k8s.io images export "$WORK/base.tar" "$BASE_IMAGE"
/usr/bin/python3 "$HERE/build-oci.py" --base "$WORK/base.tar" --jsp "$JSP" \
  --out "$WORK/image.tar" --ref "$REF" --commit "$COMMIT" --app-version "$APP_VERSION"
ctr -n k8s.io images import "$WORK/image.tar"
ctr -n k8s.io images push --plain-http --platform linux/amd64 \
  -u "giteaadmin:$GITEA_TOKEN" "$REF" 2>&1 | sed "s/$GITEA_TOKEN/***/g"
echo "$REF" > /tmp/tomcat-2-image-ref
echo "pushed $REF (commit=$COMMIT, APP_VERSION=$APP_VERSION)"
