#!/usr/bin/env bash
# tomcat-5 不可变镜像构建：由 Jenkins Pipeline 通过 SSH 在 10.20.50.151 上调用。
# 以 pipelines/tomcat-5/app/index.jsp 覆盖基础 Tomcat 镜像的 ROOT/index.jsp，
# 生成 OCI 镜像并推送到内网 Gitea Registry，tag 为 tomcat-5-<git-short-sha>（不可变，拒绝覆盖）。
# 用法：bash pipelines/tomcat-5/scripts/build-image.sh <commit_sha> <app_version>
set -euo pipefail
COMMIT="${1:?用法：$0 <commit_sha> <app_version>}"
APP_VERSION="${2:?用法：$0 <commit_sha> <app_version>}"
: "${GITEA_TOKEN:=$(kubectl -n argocd get secret repo-gitea -o jsonpath='{.data.password}' | base64 -d)}"
: "${GITEA_TOKEN:?need GITEA_TOKEN}"

BASE_IMAGE="${BASE_IMAGE:-docker.m.daocloud.io/library/tomcat:10.1-jdk21-temurin}"
REGISTRY="${REGISTRY:-10.20.50.151:30085/giteaadmin/tomcat-images}"
REGISTRY_HOST="${REGISTRY%%/*}"
REPO="${REGISTRY#*/}"
APP="tomcat-5"
HERE="$(cd "$(dirname "$0")" && pwd)"
JSP="$HERE/../app/index.jsp"
WORK="/tmp/tomcat-5-image-build"
mkdir -p "$WORK"

TAG="${APP}-${COMMIT}"
REF="${REGISTRY}:${TAG}"

# 不可变保证：tag 已存在直接拒绝覆盖
if curl -fsSI --max-time 8 -u "giteaadmin:$GITEA_TOKEN" \
  -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
  "http://${REGISTRY_HOST}/v2/${REPO}/manifests/${TAG}" >/dev/null 2>&1; then
  echo "镜像 tag 已存在，拒绝覆盖：$REF"
  echo "$REF" > /tmp/tomcat-5-image-ref
  exit 0
fi

ctr -n k8s.io images export "$WORK/base.tar" "$BASE_IMAGE"
/usr/bin/python3 "$HERE/build-oci.py" --base "$WORK/base.tar" --jsp "$JSP" \
  --out "$WORK/image.tar" --ref "$REF" --commit "$COMMIT" --app-version "$APP_VERSION"
ctr -n k8s.io images import "$WORK/image.tar"
ctr -n k8s.io images push --plain-http --platform linux/amd64 \
  -u "giteaadmin:$GITEA_TOKEN" "$REF" 2>&1 | sed "s/$GITEA_TOKEN/***/g"
echo "$REF" > /tmp/tomcat-5-image-ref
echo "pushed $REF (commit=$COMMIT, APP_VERSION=$APP_VERSION)"
