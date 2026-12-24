#!/usr/bin/env bash
# Argo Rollouts 端到端验证（在 master151-v3 上执行）。
set -euo pipefail
echo "=== 控制器 ==="
kubectl -n argo-rollouts get pods -o wide
echo "=== CRD ==="
kubectl get crd | grep -E '(rollouts|analysisruns|analysistemplates|experiments)\.argoproj\.io'
echo "=== kubectl 插件 ==="
kubectl argo rollouts version --short
echo "=== 指标 Service ==="
kubectl -n argo-rollouts get svc argo-rollouts-metrics
echo "=== Rollout 状态 ==="
kubectl -n tomcat-1 get rollout,analysisrun -o wide 2>/dev/null || true
