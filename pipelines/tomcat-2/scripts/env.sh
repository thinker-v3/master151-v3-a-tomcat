#!/usr/bin/env bash
# 解析环境参数：ENV=dev|test|prod（也可由位置参数传入），导出 NS / NODE_PORT / URL / APP / ENV
# 在 151 上用法示例：ENV=dev bash scripts/verify.sh  /  auto-canary.sh dev status
_pipeline_env_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$_pipeline_env_dir/pipeline.env"

APP="$NAME"
ENV="${ENV:-${1:-$DEFAULT_ENV}}"
case "$ENV" in
  prod) NS="$PROD_NS"; NODE_PORT="$PROD_PORT"; REPLICAS="$PROD_REPLICAS" ;;
  test) NS="$TEST_NS"; NODE_PORT="$TEST_PORT"; REPLICAS="$TEST_REPLICAS" ;;
  dev)  NS="$DEV_NS";  NODE_PORT="$DEV_PORT";  REPLICAS="$DEV_REPLICAS" ;;
  *) echo "未知环境：$ENV（可选 prod|test|dev）" >&2; exit 2 ;;
esac
URL="http://10.20.50.151:${NODE_PORT}/"
# Argo CD Application 名：prod 沿用 tomcat-2，其余 tomcat-2-<env>
if [ "$ENV" = "prod" ]; then APP_ARGO="$APP"; else APP_ARGO="$APP-$ENV"; fi
