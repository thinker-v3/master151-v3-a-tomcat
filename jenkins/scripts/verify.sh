#!/usr/bin/env bash
# 验证 Jenkins 平台与 tomcat-5-canary Job（在 10.20.50.151 上执行）。
set -euo pipefail
echo "=== Deployment / Service ==="
kubectl -n jenkins get deploy,svc,pod -o wide
echo "=== 登录与 Job 检查 ==="
curl -fsS -o /dev/null -w "login page HTTP %{http_code}\n" --max-time 15 http://127.0.0.1:30099/login
curl -fsS -g -u 'admin:Jenkins151' --max-time 15 \
  'http://127.0.0.1:30099/api/json?tree=jobs[name,url,buildable,lastBuild[number,result]]' \
  | python3 -m json.tool
echo "=== 容器内工具检查 ==="
kubectl -n jenkins exec deploy/jenkins -- bash -lc 'kubectl version --client=true | head -3; kubectl argo rollouts version | head -3'
