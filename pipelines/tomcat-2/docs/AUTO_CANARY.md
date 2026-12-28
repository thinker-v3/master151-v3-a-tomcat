# tomcat-2 自动金丝雀（Argo Rollouts + Istio Gateway + Prometheus）

## 环境与选型

- 集群：master151-v3-a（K8s v1.38.0，151–154，Istio 1.32.2 ambient）
- 控制器：Argo Rollouts v1.8.3（详见 [argo-rollouts/docs/INSTALL.md](../../../argo-rollouts/docs/INSTALL.md)）
- 纳管模式：**GitOps 多环境** —— 目录为 kustomize 标准结构：`base/`（环境无关清单）+ `overlays/{dev,test,prod}`（命名空间/副本数/APP_VERSION/APP_ENV/端口差异）。三个 Argo CD Application 分别同步对应 overlay（`selfHeal: true`、`prune: true`）：

  | 环境 | Argo CD Application | 命名空间 | 入口 | 副本 | 版本 |
  |---|---|---|---|---|---|
  | prod | `tomcat-2-prod` | `tomcat-2-prod` | http://10.20.50.151:30089/ | 3 | v5（不可变镜像 `tomcat-2-0e6e0f69`） |
  | test | `tomcat-2-test` | `tomcat-2-test` | http://10.20.50.151:30092/ | 2 | v2 |
  | dev | `tomcat-2-dev` | `tomcat-2-dev` | http://10.20.50.151:30091/ | 1 | v2 |

- 命名规范：命名空间与 Application 统一 `<app>-<env>`，镜像 tag 统一 `<app>-<git-short-sha>`（不可变），详见 [NAMING.md](NAMING.md)。
- 命名空间：各环境独立（如 prod `tomcat-2-prod`，label `istio.io/dataplane-mode: ambient`，由各 overlay 的 `00-namespace.yaml` 声明并由 Argo CD 按 `sync-wave: -1` 创建）
- 入口：Gateway API `tomcat-2-gateway`（`gatewayClassName: istio`，`networking.istio.io/service-type: NodePort`）拉起网关，Service `tomcat-2-gateway-istio` 按环境固定 NodePort **`30089`(prod) / `30092`(test) / `30091`(dev)**（`ENV=<env> scripts/bootstrap.sh`）；同一组网关 Pod 又被原生 `Gateway/tomcat-2-gateway-legacy` 选中。
  - ambient 的 waypoint 只处理网格内客户端流量，外部 NodePort 请求会绕过它，所以入口走 Istio 网关。
- 权重路由：`VirtualService/tomcat-2-canary` 绑定 `tomcat-2-gateway-legacy`，Argo Rollouts 原生 `trafficRouting.istio.virtualServices` 改写 `primary` 路由权重。
- 版本分桶：`Service/tomcat-2-stable`、`Service/tomcat-2-canary`（selector 仅 `app=tomcat-2`，控制器自动追加 `rollouts-pod-template-hash`）。
- 指标源：`http://prometheus-server.istio-system.svc.cluster.local`，网关 Envoy 上报 `istio_requests_total`、`istio_request_duration_milliseconds_bucket`（带 `destination_service_name=tomcat-2-canary/stable`）。

## 自动判定规则（AnalysisTemplate `tomcat-2-canary-auto`）

| 指标 | PromQL | 默认阈值 | 失败条件 |
|---|---|---|---|
| `canary-5xx-rate` | canary 服务 5xx 请求率 | `0.05`（5%） | `result[0] > 0.05` |
| `canary-p95-latency` | canary 服务 P95 延迟（ms） | `2000 ms` | `result[0] > 2000` |

采样：`initialDelay: 10s`、`interval: 10s`、`count: 3`、`failureLimit: 0`，每档约 30 秒。阈值通过 Rollout `analysis` step 的 `args` 传入，便于演练调整。

> 无流量时 `rate()` 为 NaN，比较不成立会判成功；**演练期间必须持续打流量**。

## 发布步骤

```text
setWeight 10 → pause 15s → analysis → setWeight 50 → pause 15s → analysis → setWeight 100
```

任一 analysis 失败 → Rollout 自动 `Degraded`，VirtualService 权重回到 stable 100%，无需人工 abort。

## 日常发布（GitOps）

```bash
# 1) 本地改 Git：overlays/<env>/kustomization.yaml 中 env/0/value 的 APP_VERSION（及 pipeline.env 的 VERSION）
git commit -am "release(tomcat-2): v2" && git push
# 2) Argo CD 自动 Sync 后观察自动金丝雀
auto-canary tomcat-2 watch 60         # 观察自动推进
auto-canary tomcat-2 runs             # 查看 AnalysisRun 指标
auto-canary tomcat-2 traffic 100      # 从 http://10.20.50.151:30089/ 打流量统计版本分布
```

- 版本发布的唯一入口是 Git（`v1` → `v2` 改 `APP_VERSION` 并 push）；`auto-canary tomcat-2 setver` 在 GitOps 模式下会拒绝执行，直接 `kubectl patch` 会被 Argo CD `selfHeal` 还原。
- Argo CD 对 VirtualService 配置了 `ignoreDifferences`（忽略 `route[].weight`），因此控制器改写权重不会被 selfHeal 当成漂移还原。
- 观察入口：Argo CD 页面 `http://10.20.50.151:30083/` → Applications → `tomcat-2-prod` / `tomcat-2-test` / `tomcat-2-dev`；或 `kubectl -n argocd get application tomcat-2-prod`。

## 回滚演练

把 `base/07-rollout.yaml` 两个 analysis step 的 `error-threshold` 临时改为 `"-1"`（`result[0] > -1` 恒真），递增 `APP_VERSION`，commit + push，由 Argo CD 自动同步并持续打流量：第 1 个 AnalysisRun 即 `Failed`，Rollout 自动 `Degraded`，VS 权重回退 stable 100%。演练结束把阈值改回 `0.05`、版本恢复稳定值并 push；Argo CD 同步后 Rollout 回到 `Healthy`。

## 排查

```bash
kubectl -n tomcat-2-prod get rollout,analysisrun -o wide
kubectl -n tomcat-2-prod get analysisrun <name> -o yaml | grep -A6 metricResults
kubectl -n argo-rollouts logs deploy/argo-rollouts --tail=100
kubectl -n tomcat-2-prod get vs tomcat-2-canary -o yaml
```

- `VirtualService` 的权重必须保留在 Argo CD Application 的 `ignoreDifferences` 中，否则权重会被 selfHeal 还原成 Git 里的 100/0。
- 网关 Service `tomcat-2-gateway-istio` 由 Istio 控制器生成，不归 Argo CD 管理；各环境 NodePort 由 `ENV=<env> scripts/bootstrap.sh` 一次性固定，Istio 重建网关导致端口重置时重跑即可。
- GitOps 下不要直接 `kubectl apply/patch` 清单资源：改 Git 并 push，或使用 Argo CD 页面的 Sync/Rollback。
