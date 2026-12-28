#!/usr/bin/env bash
# <pipeline> 自动金丝雀操作台（在 10.20.50.151 上执行）。
# 用法：
#   auto-canary.sh status              查看 Rollout / AnalysisRun / VirtualService 权重 / ReplicaSet
#   auto-canary.sh runs                列出历次 AnalysisRun 的指标采样与结论
#   auto-canary.sh watch [N]           每 5 秒刷新，最多 N 轮（默认 60）
#   auto-canary.sh traffic [N]         发 N 次请求（默认 100）统计命中版本
#   auto-canary.sh setver <vN>         修改 Rollout 的 APP_VERSION，触发自动金丝雀
#   auto-canary.sh jenkins [vN] [act]  通过 Jenkins Job tomcat-5-canary 构建镜像并金丝雀发布（act=deploy|rollback|status）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"
NS="$NS"
ROLLOUT="$NAME"
URL="${URL:-http://10.20.50.151:$NODE_PORT/}"

cmd=${1:-status}
shift || true

case "$cmd" in
  status)
    echo "=== Rollout ($ROLLOUT) ==="
    kubectl -n "$NS" get rollout "$ROLLOUT" -o jsonpath='{.status.phase} step={.status.currentStepIndex} ver={.spec.template.spec.containers[0].env[0].value}{"\n"}'
    echo "=== AnalysisRun ==="
    kubectl -n "$NS" get analysisrun -o custom-columns='NAME:.metadata.name,PHASE:.status.phase' 2>/dev/null || true
    echo "=== VirtualService 权重 ==="
    kubectl -n "$NS" get virtualservice "$NAME-canary" -o jsonpath='{.spec.http[0].route[*].destination.host}{" => "}{.spec.http[0].route[*].weight}{"\n"}'
    echo "=== ReplicaSet ==="
    kubectl -n "$NS" get rs -l "app=$NAME" -o custom-columns='NAME:.metadata.name,DESIRED:.spec.replicas,READY:.status.readyReplicas,HASH:.metadata.labels.rollouts-pod-template-hash'
    ;;
  runs)
    for ar in $(kubectl -n "$NS" get analysisrun -o jsonpath='{.items[*].metadata.name}' 2>/dev/null); do
      echo "--- $ar ---"
      kubectl -n "$NS" get analysisrun "$ar" -o json | python3 -c '
import sys, json
d = json.load(sys.stdin)
print("  phase:", d.get("status", {}).get("phase"))
print("  args:", " ".join("%s=%s" % (a["name"], a["value"]) for a in d.get("spec", {}).get("args", [])))
for m in d.get("status", {}).get("metricResults", []):
    vals = [x.get("value") for x in m.get("measurements", [])[:3]]
    print("  %s: %s values=%s" % (m["name"], m.get("phase"), vals))
'
    done
    ;;
  watch)
    n=${1:-60}
    echo "=== 观察 $ROLLOUT 自动金丝雀，每 5 秒刷新，最多 $n 轮 ==="
    for i in $(seq 1 "$n"); do
      phase=$(kubectl -n "$NS" get rollout "$ROLLOUT" -o jsonpath='{.status.phase}' 2>/dev/null || true)
      step=$(kubectl -n "$NS" get rollout "$ROLLOUT" -o jsonpath='{.status.currentStepIndex}' 2>/dev/null || true)
      w=$(kubectl -n "$NS" get virtualservice "$NAME-canary" -o jsonpath='{.spec.http[0].route[1].weight}' 2>/dev/null || true)
      ar=$(kubectl -n "$NS" get analysisrun -o jsonpath='{range .items[*]}{.metadata.name}:{.status.phase} {end}' 2>/dev/null || true)
      echo "t=$i phase=$phase step=$step canaryWeight=$w analysis=$ar"
      [ "$i" -gt 2 ] && { [ "$phase" = "Healthy" ] || [ "$phase" = "Degraded" ]; } && break
      sleep 5
    done
    ;;
  traffic)
    n=${1:-100}
    echo "=== 从 $URL 发 $n 次请求统计版本 ==="
    for i in $(seq 1 "$n"); do
      curl -s --max-time 5 "$URL" | grep -oE '版本</span><span class="v">[^<]+' | sed 's/.*>//'
    done | sort | uniq -c
    ;;
  setver)
    ver=${1:?用法：auto-canary.sh setver v2}
    kubectl -n "$NS" patch rollout "$ROLLOUT" --type=json \
      -p="[{\"op\":\"replace\",\"path\":\"/spec/template/spec/containers/0/env/0/value\",\"value\":\"$ver\"}]"
    echo "APP_VERSION=$ver 已触发自动金丝雀，执行 auto-canary.sh watch 观察"
    ;;
  jenkins)
    exec bash "$ROOT/scripts/jenkins-trigger.sh" "${1:-v2}" "${2:-deploy}"
    ;;
  *)
    echo "用法：$0 {status|runs|watch [N]|traffic [N]|setver <vN>|jenkins [vN] [act]}" >&2
    exit 2
    ;;
esac
