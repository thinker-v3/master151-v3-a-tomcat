#!/usr/bin/env bash
# <pipeline> 自动金丝雀操作台（在 10.20.50.151 上执行）。
# 用法（ENV=dev|test|prod，默认 prod；也可写 auto-canary.sh dev status）：
#   auto-canary.sh status              查看 Rollout / AnalysisRun / VirtualService 权重 / ReplicaSet
#   auto-canary.sh runs                列出历次 AnalysisRun 的指标采样与结论
#   auto-canary.sh watch [N]           每 5 秒刷新，最多 N 轮（默认 60）
#   auto-canary.sh traffic [N]         发 N 次请求（默认 100）统计命中版本
#   auto-canary.sh setver <vN>         GitOps 流水线不支持，请改 Git 并 push（Argo CD 自动同步）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "${1:-}" in dev|test|prod) ENV="$1"; shift ;; esac
. "$ROOT/scripts/env.sh" "${ENV:-}"
ROLLOUT="$APP"

cmd=${1:-status}
shift || true

case "$cmd" in
  status)
    echo "=== 环境：$ENV（ns=$NS / 入口 $URL / Argo CD Application=$APP_ARGO）==="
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
    echo "tomcat-2 是 GitOps 流水线（Argo CD 管理）：直接 patch 会被 selfHeal 还原。" >&2
    echo "标准发布：1) 改 app/index.jsp 并 commit/push；2) build-image.sh 生成不可变 tag <app>-<git-short-sha>；" >&2
    echo "3) 改 pipelines/tomcat-2/overlays/$ENV/kustomization.yaml 的 APP_VERSION 与 image（及 pipeline.env 的 ${ENV^^}_VERSION），git commit/push。" >&2
    exit 1
    ;;
  *)
    echo "用法：$0 {status|runs|watch [N]|traffic [N]|setver <vN>}" >&2
    exit 2
    ;;
esac
