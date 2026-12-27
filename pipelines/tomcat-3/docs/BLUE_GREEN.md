# tomcat-3 蓝绿发布实验（Blue-Green）

## 1. 与金丝雀的本质差别

1. 金丝雀（tomcat-1/2/4）：同一个 Service 后面同时挂着新旧两拨 Pod，靠 Istio VirtualService / Flagger 改写流量百分比逐步放行，两版本同时在线。
2. 蓝绿（tomcat-3）：新旧两套完整环境（Blue = 当前 active，Green = preview），线上 100% 只指向 active；新版本在 preview 独立验收通过后，把 `activeService` 的 `rollouts-pod-template-hash` 一次性翻到新 RS。
3. 代价与收益：蓝绿资源翻倍（两套 Pod 并行）、但切换与回滚是一次原子 selector 变更，不存在「按权重收敛」「长连接粘在旧版本」问题；金丝雀省资源、能小流量试错，但回滚要等权重收敛。

## 2. 对象拓扑

```text
active  30090 -> tomcat-3-gateway-istio        -> VS tomcat-3-active  -> Svc tomcat-3-active  --hash--> active RS (v1)
preview 30096 -> tomcat-3-preview-gateway-istio -> VS tomcat-3-preview -> Svc tomcat-3-preview --hash--> preview RS (v2)
```

1. 两个 Service 的 `spec.selector` 在 Git 里只写 `app: tomcat-3`；`rollouts-pod-template-hash` 由 Argo Rollouts 控制器注入。
2. `argocd/applications/tomcat-3.yaml` 用 `ignoreDifferences` 忽略该 hash 字段，防止 `selfHeal` 把蓝绿切换还原。
3. VirtualService 固定 100% 指向 Service 名，蓝绿不需要忽略 `.spec.http[].route[].weight`（与 tomcat-2 的关键差异）。

## 3. 发布与门禁流程

1. Git 改 `manifests/07-rollout.yaml` 的 `APP_VERSION: "v2"` 并 push。
2. Argo CD 自动 Sync（约 3 分钟轮询）→ Argo Rollouts 创建 v2 ReplicaSet，`tomcat-3-preview` 切到 v2，`tomcat-3-active` 仍为 v1。
3. `prePromotionAnalysis` 自动查询 Prometheus 中 `destination_service_name="tomcat-3-preview"` 的 5xx 率与 P95（持续打 preview 流量才有真实样本）。
4. 门禁通过 + 人工确认 preview 页面后执行 `auto-canary tomcat-3 promote`，active 一次性切到 v2；`scaleDownDelaySeconds: 600` 让 v1 RS 再保留 10 分钟。
5. 门禁失败则 Rollout `Degraded` 并自动 abort，active 全程保持 v1 不中断。

## 4. 演练脚本（在 151 上）

```bash
# 1) 初次引导（已完成后无需重复）
GITEA_TOKEN=*** bash argocd/scripts/setup-tomcat-3.sh
bash pipelines/tomcat-3/scripts/verify.sh

# 2) 发布 v2 并观察进入 Paused
sed -i 's/value: "v1"/value: "v2"/' pipelines/tomcat-3/manifests/07-rollout.yaml
# commit + push 到 Gitea 后：
auto-canary tomcat-3 watch 30
auto-canary tomcat-3 status
auto-canary tomcat-3 traffic 20 active     # 应全部 v1
auto-canary tomcat-3 traffic 20 preview    # 应全部 v2
auto-canary tomcat-3 runs                  # 门禁采样与结论

# 3) 人工审批切流
auto-canary tomcat-3 promote
auto-canary tomcat-3 traffic 20 active     # 应全部 v2

# 4) 秒级回滚（10 分钟保留期内）
kubectl -n tomcat-3 argo rollouts undo tomcat-3
auto-canary tomcat-3 traffic 20 active     # 应回到 v1
# 同时把 Git 的 APP_VERSION 改回 v1 并 push，避免 Argo CD 再次拉回 v2

# 5) 门禁失败演练（active 不受影响）
# 临时把 07-rollout.yaml 的 latency-threshold 改为 "1" 并 push，同时持续打 preview 流量：
auto-canary tomcat-3 traffic 100 preview &
auto-canary tomcat-3 watch 30
auto-canary tomcat-3 runs
# 确认 Degraded / active 仍为稳定版本后，恢复阈值并 abort
auto-canary tomcat-3 abort
```

## 5. 真实生产映射

1. Git 是「期望版本与策略」的事实来源；`promote/abort` 是运行时审批闸门，与变更单审批一一对应，不回写 Git。
2. preview 入口就是「预发/灰度环境」，只是与 active 共享同一套 Rollout 模板与镜像仓库，资源开销可控。
3. 若需要部分流量试错而不是整批切换，应回到金丝雀（tomcat-2 / tomcat-4）；两种策略并存正是为了按变更风险选型。
