#!/usr/bin/env bash
# 从模板 pipelines/_template 生成一条新的金丝雀流水线。
# 用法：bash scripts/new-pipeline.sh <name> <nodePort> [version]
#   name     流水线名 / 命名空间，如 tomcat-2（小写字母、数字、连字符）
#   nodePort 入口网关 NodePort，30000-32767 且未占用，如 30089
#   version  初始 APP_VERSION，默认 v1
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
NAME="${1:?用法：$0 <name> <nodePort> [version]}"
PORT="${2:?用法：$0 <name> <nodePort> [version]}"
VER="${3:-v1}"

[[ "$NAME" =~ ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ ]] || { echo "非法名称：${NAME}（需小写字母/数字/连字符）"; exit 2; }
[[ "$PORT" =~ ^[0-9]+$ ]] && [ "$PORT" -ge 30000 ] && [ "$PORT" -le 32767 ] || { echo "非法 NodePort：${PORT}（30000-32767）"; exit 2; }
DEST="$REPO/pipelines/$NAME"
# 已存在时：仅含 .gitkeep 的空占位目录可直接复用（如 tomcat-2、tomcat-3），其余拒绝覆盖
if [ -e "$DEST" ]; then
  extra="$(cd "$DEST" && find . -mindepth 1 -maxdepth 1 ! -name '.gitkeep' | head -n 1)"
  [ -n "$extra" ] && { echo "已存在且非空：$DEST"; exit 1; }
  if git -C "$REPO" ls-files --error-unmatch "pipelines/$NAME/.gitkeep" >/dev/null 2>&1; then
    git -C "$REPO" rm -q -f "pipelines/$NAME/.gitkeep"
  else
    rm -f "$DEST/.gitkeep"
  fi
fi
[ -d "$REPO/pipelines/_template" ] || { echo "缺少模板 pipelines/_template"; exit 1; }

mkdir -p "$DEST"/{manifests,scripts,docs,logs}
while IFS= read -r rel; do
  mkdir -p "$DEST/$(dirname "$rel")"
  cat "$REPO/pipelines/_template/$rel" > "$DEST/$rel"
done < <(cd "$REPO/pipelines/_template" && find . -type f | sed 's|^\./||')
python3 - "$DEST" "$NAME" "$PORT" "$VER" <<'PY'
import os, sys
dest, name, port, ver = os.path.abspath(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
repl = {"__NAME__": name, "__NODE_PORT__": port, "__VERSION__": ver, "__URL__": "http://10.20.50.151:%s/" % port}
for root, _, files in os.walk(dest):
    for fn in files:
        if not fn.endswith((".yaml", ".md", ".env", ".sh", ".jsp")):
            continue
        p = os.path.join(root, fn)
        s = open(p, encoding="utf-8").read()
        for k, v in repl.items():
            s = s.replace(k, v)
        open(p, "w", encoding="utf-8").write(s)
PY
chmod +x "$DEST"/scripts/*.sh

# 检查残留占位符
if grep -rnE '__[A-Z_]+__' "$DEST" >/dev/null 2>&1; then
  echo "警告：仍有未替换占位符："
  grep -rnE '__[A-Z_]+__' "$DEST" || true
  exit 1
fi

echo "已生成流水线：pipelines/${NAME}（NS=$NAME, NodePort=$PORT, VERSION=$VER, URL=http://10.20.50.151:$PORT/）"
echo "下一步：部署到 151："
echo "  scp -r pipelines/$NAME root@10.20.50.151:/root/canary/$NAME"
echo "  ssh root@10.20.50.151 'bash /root/canary/$NAME/scripts/deploy.sh'"
