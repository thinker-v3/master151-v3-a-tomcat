#!/usr/bin/env bash
# tomcat-3 蓝绿发布操作台（在 10.20.50.151 上执行，由 /usr/local/bin/auto-canary 分发）。
# 用法：
#   auto-canary tomcat-3 status             查看 Rollout / active-preview selector / AnalysisRun
#   auto-canary tomcat-3 runs               列出门禁 AnalysisRun 的指标采样与结论
#   auto-canary tomcat-3 watch [N]          每 5 秒刷新，最多 N 轮（默认 30）
#   auto-canary tomcat-3 traffic [N] [slot] 统计 active|preview 入口（默认 active）的版本分布
#   auto-canary tomcat-3 promote            人工审批：把 active 一次性切到 preview 版本
#   auto-canary tomcat-3 abort              放弃本次预览，active 保持旧版本
#   auto-canary tomcat-3 setver <vN>        GitOps 流水线不支持，请改 Git 并 push
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"

cmd=${1:-status}
shift || true

case "$cmd" in
  status)
    echo "=== 蓝绿流水线 $NAME（ns=$NS）==="
    echo "active  $URL"
    echo "preview $PREVIEW_URL"
    echo "=== Rollout ==="
    kubectl -n "$NS" get rollout "$NAME" -o jsonpath='phase={.status.phase} ver={.spec.template.spec.containers[0].env[0].value}{"\n"}'
    echo "=== active / preview Service selector hash ==="
    kubectl -n "$NS" get svc "$NAME-active" "$NAME-preview" -o custom-columns='NAME:.metadata.name,HASH:.spec.selector.rollouts-pod-template-hash'
    echo "=== ReplicaSet ==="
    kubectl -n "$NS" get rs -l "app=$NAME" -o custom-columns='NAME:.metadata.name,DESIRED:.spec.replicas,READY:.status.readyReplicas,HASH:.metadata.labels.rollouts-pod-template-hash'
    echo "=== AnalysisRun（门禁）==="
    kubectl -n "$NS" get analysisrun -o custom-columns='NAME:.metadata.name,PHASE:.status.phase' 2>/dev/null || true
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
    n=${1:-30}
    echo "=== 观察 $NAME 蓝绿状态，每 5 秒刷新，最多 $n 轮 ==="
    for i in $(seq 1 "$n"); do
      phase=$(kubectl -n "$NS" get rollout "$NAME" -o jsonpath='{.status.phase}' 2>/dev/null || true)
      ah=$(kubectl -n "$NS" get svc "$NAME-active" -o jsonpath='{.spec.selector.rollouts-pod-template-hash}' 2>/dev/null || true)
      ph=$(kubectl -n "$NS" get svc "$NAME-preview" -o jsonpath='{.spec.selector.rollouts-pod-template-hash}' 2>/dev/null || true)
      ar=$(kubectl -n "$NS" get analysisrun -o jsonpath='{range .items[*]}{.metadata.name}:{.status.phase} {end}' 2>/dev/null || true)
      echo "t=$i phase=$phase activeHash=$ah previewHash=$ph analysis=$ar"
      [ "$i" -gt 2 ] && [ "$phase" = "Paused" ] && break
      sleep 5
    done
    ;;
  traffic)
    n=${1:-20}
    slot=${2:-active}
    [ "$slot" = "active" ] && url="$URL" || url="$PREVIEW_URL"
    echo "=== 从 $slot 入口（$url）发 $n 次请求统计版本 ==="
    for i in $(seq 1 "$n"); do
      curl -s --max-time 5 "$url" | grep -oE '版本</span><span class="v">[^<]+' | sed 's/.*>//'
    done | sort | uniq -c
    ;;
  promote)
    echo "=== 人工审批：active 切到 preview 版本 ==="
    kubectl -n "$NS" argo rollouts promote "$NAME"
    ;;
  abort)
    echo "=== 放弃预览：active 保持旧版本，清理 preview ==="
    kubectl -n "$NS" argo rollouts abort "$NAME"
    ;;
  setver)
    echo "tomcat-3 是 GitOps 流水线（Argo CD 管理）：直接 patch 会被 selfHeal 还原。" >&2
    echo "请修改 pipelines/tomcat-3/manifests/07-rollout.yaml 的 APP_VERSION（及 pipeline.env 的 VERSION），git commit/push，由 Argo CD 自动同步触发蓝绿预览。" >&2
    exit 1
    ;;
  *)
    echo "用法：$0 {status|runs|watch [N]|traffic [N] [active|preview]|promote|abort|setver <vN>}" >&2
    exit 2
    ;;
esac
