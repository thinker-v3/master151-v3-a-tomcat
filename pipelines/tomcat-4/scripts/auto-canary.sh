#!/usr/bin/env bash
# tomcat-4（Flagger 引擎）金丝雀操作台（在 10.20.50.151 上执行，纳入 auto-canary 统一入口）。
# 用法：
#   auto-canary.sh status              查看 Canary / VirtualService 权重 / Deployment
#   auto-canary.sh runs                查看 Canary conditions 与最近 Flagger 事件
#   auto-canary.sh watch [N]           每 5 秒刷新，最多 N 轮（默认 60）
#   auto-canary.sh traffic [N]         发 N 次请求（默认 100）统计命中版本
#   auto-canary.sh setver <vN>         改 02-deployment.yaml 的 APP_VERSION 并 deploy.sh，触发 Flagger 金丝雀
#   auto-canary.sh drill <vN>          强制失败演练：临时把成功率门槛提到 101，发版→自动回滚后恢复门槛
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"
ROLLOUT="$NAME"
VS="$NAME"

cmd=${1:-status}
shift || true

case "$cmd" in
  status)
    echo "=== Flagger Canary ($ROLLOUT) ==="
    kubectl -n "$NS" get canary "$ROLLOUT" -o custom-columns='NAME:.metadata.name,PHASE:.status.phase,WEIGHT:.status.canaryWeight,ITER:.status.iterations,FAILED:.status.failedChecks'
    kubectl -n "$NS" get canary "$ROLLOUT" -o jsonpath='phase={.status.phase} weight={.status.canaryWeight} iter={.status.iterations} failed={.status.failedChecks}{"\n"}'
    echo "=== VirtualService 权重 ==="
    kubectl -n "$NS" get virtualservice "$VS" -o jsonpath='{.spec.http[0].route[*].destination.host}{" => "}{.spec.http[0].route[*].weight}{"\n"}' 2>/dev/null || true
    echo "=== Deployments ==="
    kubectl -n "$NS" get deploy -o custom-columns='NAME:.metadata.name,DESIRED:.spec.replicas,READY:.status.readyReplicas' | grep -E "^(NAME|$NAME)"
    ;;
  runs)
    echo "=== Canary conditions ==="
    kubectl -n "$NS" get canary "$ROLLOUT" -o json | python3 -c '
import sys, json
d = json.load(sys.stdin)
for c in d.get("status", {}).get("conditions", []):
    print("  %s: %s (%s) %s" % (c.get("type"), c.get("status"), c.get("reason", ""), c.get("message", "")))
'
    echo "=== 最近 Flagger 事件 ==="
    kubectl -n "$NS" get events --sort-by=.lastTimestamp | grep -i "flagger\|$NAME" | tail -20 || true
    ;;
  watch)
    n=${1:-60}
    echo "=== 观察 $ROLLOUT（Flagger），每 5 秒刷新，最多 $n 轮 ==="
    for i in $(seq 1 "$n"); do
      phase=$(kubectl -n "$NS" get canary "$ROLLOUT" -o jsonpath='{.status.phase}' 2>/dev/null || true)
      w=$(kubectl -n "$NS" get canary "$ROLLOUT" -o jsonpath='{.status.canaryWeight}' 2>/dev/null || true)
      it=$(kubectl -n "$NS" get canary "$ROLLOUT" -o jsonpath='{.status.iterations}' 2>/dev/null || true)
      f=$(kubectl -n "$NS" get canary "$ROLLOUT" -o jsonpath='{.status.failedChecks}' 2>/dev/null || true)
      vs=$(kubectl -n "$NS" get virtualservice "$VS" -o jsonpath='{.spec.http[0].route[*].weight}' 2>/dev/null || true)
      echo "t=$i phase=$phase weight=$w iter=$it failed=$f vs=$vs"
      [ "$i" -gt 2 ] && { [ "$phase" = "Succeeded" ] || [ "$phase" = "Failed" ]; } && break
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
    DEPLOY="$ROOT/manifests/02-deployment.yaml"
    python3 - "$DEPLOY" "$ver" <<'PY'
import sys
p, ver = sys.argv[1], sys.argv[2]
s = open(p).read()
import re
s2 = re.sub(r'(- name: APP_VERSION\n\s+value: ")[^"]+(")', lambda m: m.group(1) + ver + m.group(2), s, count=1)
assert s2 != s, "未找到 APP_VERSION"
open(p, "w").write(s2)
PY
    bash "$ROOT/scripts/deploy.sh"
    echo "APP_VERSION=$ver 已更新，Flagger 自动金丝雀已启动，执行 auto-canary.sh watch 观察"
    ;;
  drill)
    ver=${1:?用法：auto-canary.sh drill v9}
    CANARY_MF="$ROOT/manifests/05-canary.yaml"
    echo "=== 强制失败演练：临时把成功率门槛提到 101（恒失败），发布 $ver ==="
    python3 - "$CANARY_MF" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
assert "min: 95" in s, "未找到 min: 95"
open(p, "w").write(s.replace("min: 95", "min: 101", 1))
PY2
    kubectl apply -f "$CANARY_MF"
    bash "$ROOT/scripts/auto-canary.sh" setver "$ver"
    echo "=== 等待 Flagger 判定失败并回滚（threshold=5 × interval=30s，持续打流量）==="
    ( while true; do curl -s -o /dev/null --max-time 3 "$URL"; sleep 0.2; done ) &
    TP=$!
    restore() {
      kill $TP 2>/dev/null || true
      python3 - "$CANARY_MF" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
if "min: 101" in s:
    open(p, "w").write(s.replace("min: 101", "min: 95", 1))
PY2
      kubectl apply -f "$CANARY_MF"
    }
    trap restore EXIT
    for i in $(seq 1 60); do
      phase=$(kubectl -n "$NS" get canary "$ROLLOUT" -o jsonpath='{.status.phase}' 2>/dev/null || true)
      failed=$(kubectl -n "$NS" get canary "$ROLLOUT" -o jsonpath='{.status.failedChecks}' 2>/dev/null || true)
      w=$(kubectl -n "$NS" get virtualservice "$VS" -o jsonpath='{.spec.http[0].route[*].weight}' 2>/dev/null || true)
      echo "t=$i phase=$phase failed=$failed vs=$w"
      [ "$phase" = "Failed" ] && break
      sleep 5
    done
    echo "=== 恢复门槛 min: 95 并停流量 ==="
    restore
    trap - EXIT
    ;;
  *)
    echo "用法：$0 {status|runs|watch [N]|traffic [N]|setver <vN>|drill <vN>}" >&2
    exit 2
    ;;
esac
