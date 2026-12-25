# tomcat-4 · Flagger 自动金丝雀说明

## 1. 工作原理

Flagger 是运行在 `istio-system` 的渐进式发布 Operator（`mesh provider: istio`）。它监听 `Canary` CR 并接管 `targetRef` 指向的 Deployment：

```text
Deployment/tomcat-4（只作 Pod 模板，被缩容到 0）
        │ Flagger 依据模板创建
        ├─ Deployment/tomcat-4-primary（稳定）
        └─ Deployment/tomcat-4-canary（金丝雀）
        │ Flagger 自动维护
        ├─ Service/tomcat-4、-primary、-canary
        └─ VirtualService/tomcat-4（绑定 tomcat-4-gateway-legacy，按权重分流）
```

外部访问链路（ambient 模式）：`NodePort 30093` → `tomcat-4-gateway-istio` → `Gateway/tomcat-4-gateway-legacy` → `VirtualService/tomcat-4` → `tomcat-4-primary` / `tomcat-4-canary`。

### Flux GitOps 与 Flagger 的边界

Flux（2.10.2）从 Gitea 私有仓库 `giteaadmin/master151-v3-a-tomcat` 的 `main` 分支拉取 `pipelines/tomcat-4/manifests`，凭据在 `flux-system/repo-gitea`（从 `argocd/repo-gitea` 复制，token 不进 Git）：

```text
Gitea main ──(GitRepository/flux-system, 1m)──▶ Kustomization/tomcat-4
                                                   │ 只管 00~05 静态清单
                                                   ▼
                                     Deployment/tomcat-4（模板，不声明 spec.replicas）
                                     Canary / MetricTemplate / ConfigMap / Gateway / Namespace
                                                   │ 变化触发
                                                   ▼
                                        Flagger 接管运行时资源
                                     -primary / -canary Deployment、Service、
                                     VirtualService 权重、DestinationRule
```

两条关键防冲突设计：

1. **`Kustomization/tomcat-4` 设 `prune: false`**：Flagger 与 Istio 控制器动态生成的 `-primary`/`-canary`、`VirtualService`、`tomcat-4-gateway-istio`（NodePort 30093）不会被 Flux 当成多余资源清理。
2. **`02-deployment.yaml` 不声明 `spec.replicas`**：Flagger 接管后会把模板 Deployment 缩容到 0；如果 Git 里写死 `replicas: 1`，Flux 每轮 reconcile 都会把副本拉回 1 并反复干扰金丝雀。

## 2. 自动判定

两个 `MetricTemplate` 均由 Flagger 定期查询 Prometheus（`http://prometheus-server.istio-system.svc.cluster.local:80`）：

| Canary 指标名 → 模板 | PromQL 口径 | 阈值 |
|---|---|---|
| `canary-success-rate` → `tomcat-4-success-rate` | `100 - 5xx率*100`（按 `destination_service_name="tomcat-4-canary"`） | `min: 95`（5xx ≤ 5%） |
| `canary-p95-latency` → `tomcat-4-p95-latency` | `histogram_quantile(0.95, istio_request_duration_milliseconds_bucket)` | `max: 2000`（ms） |

> **重要（踩坑记录）**：`spec.analysis.metrics[].name` **不要**使用 Flagger 内置名 `request-success-rate` / `request-duration`。Flagger 会优先执行 `runBuiltinMetricChecks`，内置 Istio 查询按 `destination_workload` / `reporter` 匹配，与 ambient 入口网关指标口径不一致，会出现 `no values found for istio metric request-success-rate` 而连续失败回滚；改用自定义指标名 + `templateRef` 后才真正执行我们自己的 PromQL。

`analysis.interval: 30s`、`threshold: 5`、`stepWeight: 10`、`maxWeight: 50`：每次权重加 10%（最高 50%，按 Flagger 习惯与主流量对半切分后完成发布），连续失败 5 次即 abort，把 VirtualService 权重回退 primary 100% 并缩容 canary。

> 与 Argo Rollouts 一致：**演练与自动判定需要持续打流量**，否则 Prometheus `rate()` 为 NaN/0，无法产生真实指标样本。

## 3. 发布与回滚（GitOps 模式）

所有变更以 Gitea `main` 为唯一事实来源。日常发布**不执行 kubectl apply / deploy.sh**，只改 Git：

```bash
# 方式 A：操作台通过 Gitea Contents API 提交（凭据取自 argocd/repo-gitea，不落盘）
auto-canary tomcat-4 setver v3          # 改 02-deployment.yaml 的 APP_VERSION 并提交
auto-canary tomcat-4 watch 60
auto-canary tomcat-4 traffic 100

# 方式 B：本地仓库改动后先 pull 后 push 到 Gitea main，Flux 1m 内自动同步

# 强制失败演练：Git 临时把 05-canary.yaml 门槛提到 101 并发布 v9，
# Flagger 连续 5 次失败自动回滚；脚本退出后把门槛与稳定版本一并恢复并提交 Git
auto-canary tomcat-4 drill v9

# 手工回滚：把 02-deployment.yaml 的 APP_VERSION 改回稳定版本并 push；
# 或 kubectl -n tomcat-4 patch canary tomcat-4 --type=merge -p '{"spec":{"suspend":true}}' 暂停后续发布
```

`deploy.sh` 仅用于首次引导（`flux install` + 复制 Gitea Secret + apply 同步源）或修复网关 NodePort 30093。

## 4. 两组 GitOps 生态的对照（学习要点）

| 维度 | Argo CD + Argo Rollouts（tomcat-2） | Flux + Flagger（tomcat-4） |
|---|---|---|
| GitOps 控制器 | `argocd`（3.6.7），`Application` | `flux-system`（2.10.2），`GitRepository` + `Kustomization` |
| 工作负载 | `Rollout` 直接替代 Deployment | 保留 Deployment 作模板，Flagger 自动生成 `-primary` / `-canary` Deployment |
| 流量控制 | `trafficRouting.istio.virtualServices` + 显式 `setWeight` 步骤 | `Canary` 内 `stepWeight / maxWeight / interval`，自动循环推进 |
| 指标判定 | `AnalysisTemplate` / `AnalysisRun`（可逐次查看每个指标采样值） | `MetricTemplate`，结果为成功率/延迟数值与 `thresholdRange` 比较 |
| 状态查看 | Argo CD UI + Rollouts Dashboard（3100） | Flux Mission Control（30094）+ Flagger Grafana `Istio Canary`（30095，`admin/Flagger151`）；CLI `flux get kustomizations`、`kubectl get/describe canary`、Event |
| 人工介入 | Dashboard/CLI 可 Promote、Abort、Retry | 通过修改 `Canary` CR（`suspend`、`skipAnalysis`）或改模板版本 |
| 防 GitOps 回写 | `ignoreDifferences` 忽略 VirtualService `route[].weight` | `prune: false` + 模板不声明 `spec.replicas` |
| 渐进式控制器 | `argo-rollouts`（`argo-rollouts` 命名空间） | `flagger`（`istio-system` 命名空间） |

## 5. 排查

```bash
kubectl -n tomcat-4 get canary tomcat-4 -o yaml | tail -40
kubectl -n tomcat-4 describe canary tomcat-4
kubectl -n istio-system logs deploy/flagger --tail=100
kubectl -n tomcat-4 get virtualservice tomcat-4 -o yaml
curl -s "http://10.106.94.64/api/v1/query?query=vector(1)"   # Prometheus 连通性
```
