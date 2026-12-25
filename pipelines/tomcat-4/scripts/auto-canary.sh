#!/usr/bin/env bash
# tomcat-4（Flux GitOps + Flagger 引擎）金丝雀操作台（在 10.20.50.151 上执行，纳入 auto-canary 统一入口）。
# 所有版本/门槛变更均通过 Gitea Contents API 写入 Git 仓库（单事实来源），由 Flux 自动同步给 Flagger；
# 凭据仅从集群 Secret argocd/repo-gitea 临时读取，不落盘、不进 Git。
# 用法：
#   auto-canary.sh status              查看 Flux / Canary / VirtualService 权重 / Deployment
#   auto-canary.sh runs                查看 Canary conditions 与最近 Flagger 事件
#   auto-canary.sh watch [N]           每 5 秒刷新，最多 N 轮（默认 60）
#   auto-canary.sh traffic [N]         发 N 次请求（默认 100）统计命中版本
#   auto-canary.sh setver <vN>         Git 提交 02-deployment.yaml 的 APP_VERSION → Flux 同步 → Flagger 金丝雀
#   auto-canary.sh drill <vN>          强制失败演练：Git 临时提门槛到 101 并发布 vN，失败回滚后自动恢复门槛与稳定版本
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/pipeline.env"
ROLLOUT="$NAME"
VS="$NAME"
DEPLOY_REL="pipelines/tomcat-4/manifests/02-deployment.yaml"
CANARY_REL="pipelines/tomcat-4/manifests/05-canary.yaml"

# 通过 Gitea API 原子更新单个文件（GET sha → PUT content），等价于一次 commit+push。
gitea_put_file() {
  local path="$1" message="$2" mode="$3" arg="$4"
  local token
  token=$(kubectl -n argocd get secret repo-gitea -o jsonpath='{.data.password}' | base64 -d)
  python3 - "$GITEA_BASE" "$GITEA_REPO" "$GITEA_BRANCH" "$path" "$token" "$message" "$mode" "$arg" <<'PY'
import sys, json, base64, re, urllib.request
base, repo, branch, path, token, message, mode, arg = sys.argv[1:9]
url = f"{base}/api/v1/repos/{repo}/contents/{path}"
headers = {"Authorization": f"token {token}", "Accept": "application/json"}
with urllib.request.urlopen(urllib.request.Request(url + f"?ref={branch}", headers=headers), timeout=20) as r:
    obj = json.load(r)
text = base64.b64decode(obj["content"]).decode("utf-8")
new = text
if mode in ("version", "restore"):
    new = re.sub(r'(- name: APP_VERSION\n\s+value: ")[^"]+(")', lambda m: m.group(1) + arg + m.group(2), new, count=1)
if mode in ("threshold", "restore"):
    assert "min: 95" in new or "min: 101" in new, "未找到 min: 95/101"
    new = new.replace("min: 101", "min: 95").replace("min: 95", "min: 101") if mode == "threshold" else new.replace("min: 101", "min: 95")
if new == text:
    print(f"  [git] {path}: NO_CHANGE")
    sys.exit(0)
payload = json.dumps({
    "content": base64.b64encode(new.encode("utf-8")).decode("ascii"),
    "message": message,
    "branch": branch,
    "sha": obj["sha"],
}).encode("utf-8")
req = urllib.request.Request(url, data=payload, headers={**headers, "Content-Type": "application/json"}, method="PUT")
with urllib.request.urlopen(req, timeout=30) as r:
    res = json.load(r)
    print(f"  [git] {path} -> {res.get('commit', {}).get('sha', '')[:8]} ({message})")
PY
}

flux_sync() {
  echo "=== 触发 Flux 同步（Gitea main → $NAME）==="
  flux reconcile kustomization "$NAME" -n flux-system --with-source --timeout=5m
}

# Flux reconcile 返回后 Flagger 还需 1 个同步周期（≤30s）才会把 phase 置为 Progressing，
# 等进入 Progressing 再 watch，避免误把上一轮 Succeeded 当作本轮结果。
wait_progressing() {
  for i in $(seq 1 30); do
    phase=$(kubectl -n "$NS" get canary "$ROLLOUT" -o jsonpath='{.status.phase}' 2>/dev/null || true)
    [ "$phase" = "Progressing" ] && { echo "  Flagger 已进入 Progressing（等待 ${i}×3s）"; return 0; }
    sleep 3
  done
  echo "  警告：90s 内未观察到 Progressing，请执行 auto-canary.sh status 检查"
}

cmd=${1:-status}
shift || true

case "$cmd" in
  status)
    echo "=== Flux GitOps 状态 ==="
    flux get sources git -n flux-system 2>/dev/null || true
    flux get kustomizations -n flux-system 2>/dev/null || true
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
    echo "=== GitOps 发布 $ver ==="
    gitea_put_file "$DEPLOY_REL" "tomcat-4: APP_VERSION -> $ver" version "$ver"
    flux_sync
    wait_progressing
    echo "APP_VERSION=$ver 已提交到 Gitea，Flux 已同步，Flagger 自动金丝雀已启动；执行 auto-canary.sh watch 观察"
    ;;
  drill)
    ver=${1:?用法：auto-canary.sh drill v9}
    STABLE="${VERSION}"
    echo "=== 强制失败演练：Git 临时把成功率门槛提到 101（恒失败），发布 $ver ==="
    gitea_put_file "$CANARY_REL" "tomcat-4 drill: 临时门槛 min 101" threshold 101
    gitea_put_file "$DEPLOY_REL" "tomcat-4 drill: 发布失败演练版本 $ver" version "$ver"
    flux_sync
    wait_progressing
    echo "=== 等待 Flagger 判定失败并回滚（threshold=5 × interval=30s，持续打流量）==="
    ( while true; do curl -s -o /dev/null --max-time 3 "$URL"; sleep 0.2; done ) &
    TP=$!
    restore() {
      kill $TP 2>/dev/null || true
      echo "=== 恢复 Git 稳定版本 $STABLE 与门槛 min: 95 ==="
      gitea_put_file "$DEPLOY_REL" "tomcat-4 drill: 恢复稳定版本 $STABLE" version "$STABLE"
      gitea_put_file "$CANARY_REL" "tomcat-4 drill: 恢复门槛 min 95" restore "$STABLE"
      flux_sync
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
    restore
    trap - EXIT
    ;;
  *)
    echo "用法：$0 {status|runs|watch [N]|traffic [N]|setver <vN>|drill <vN>}" >&2
    exit 2
    ;;
esac
