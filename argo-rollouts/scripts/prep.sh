#!/usr/bin/env bash
# 在 master151-v3 上预拉 Argo Rollouts 控制器镜像（4 节点，走代理）。
# 用法：bash argo-rollouts/scripts/prep.sh
set -euo pipefail
PROXY="${PROXY:-http://10.20.50.4:10809}"
IMAGE="${IMAGE:-quay.io/argoproj/argo-rollouts:v1.8.3}"
for ip in 10.20.50.151 10.20.50.152 10.20.50.153 10.20.50.154; do
  echo "=== pre-pull $IMAGE on $ip ==="
  ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@"$ip" \
    "export http_proxy=$PROXY https_proxy=$PROXY no_proxy=127.0.0.1,localhost,10.20.50.0/16,10.96.0.0/12,.svc,.cluster.local; ctr -n k8s.io images pull $IMAGE"
done
