#!/usr/bin/env bash
# 在 master151-v3-a 集群部署/重配 tomcat-1 自动金丝雀（在 151 上执行）。
# 首次部署需先运行 argo-rollouts/scripts/deploy.sh 安装 Argo Rollouts 控制器。
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

bash "$ROOT_DIR/argo-rollouts/scripts/deploy-canary.sh"
bash "$ROOT_DIR/argo-rollouts/scripts/verify.sh"
