# tomcat-1 自动金丝雀（Argo Rollouts + Istio Gateway + Prometheus）

## 环境与选型

- 集群：master151-v3-a（K8s v1.38.0，151–154，Istio 1.32.2 ambient）
- 控制器：Argo Rollouts v1.8.3（详见 [argo-rollouts/docs/INSTALL.md](../../../argo-rollouts/docs/INSTALL.md)）
- 命名空间：`tomcat-1`（`istio.io/dataplane-mode: ambient`）
- 入口：Gateway API `tomcat-1-gateway`（`gatewayClassName: istio`，`networking.istio.io/service-type: NodePort`）拉起网关，Service `tomcat-1-gateway-istio` 固定 NodePort **`30088`**；同一组网关 Pod 又被原生 `Gateway/tomcat-1-gateway-legacy` 选中。
  - ambient 的 waypoint 只处理网格内客户端流量，外部 NodePort 请求会绕过它，所以入口走 Istio 网关。
- 权重路由：`VirtualService/tomcat-1-canary` 绑定 `tomcat-1-gateway-legacy`，Argo Rollouts 原生 `trafficRouting.istio.virtualServices` 改写 `primary` 路由权重。
- 版本分桶：`Service/tomcat-1-stable`、`Service/tomcat-1-canary`（selector 仅 `app=tomcat-1`，控制器自动追加 `rollouts-pod-template-hash`）。
- 指标源：`http://prometheus-server.istio-system.svc.cluster.local`，网关 Envoy 上报 `istio_requests_total`、`istio_request_duration_milliseconds_bucket`（带 `destination_service_name=tomcat-1-canary/stable`）。

## 自动判定规则（AnalysisTemplate `tomcat-1-canary-auto`）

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

## 日常发布

```bash
auto-canary tomcat-1 setver v2        # 改 APP_VERSION 触发自动金丝雀
auto-canary tomcat-1 watch 60         # 观察自动推进
auto-canary tomcat-1 runs             # 查看 AnalysisRun 指标
auto-canary tomcat-1 traffic 100      # 从 http://10.20.50.151:30088/ 打流量统计版本分布
```

或修改 `manifests/07-rollout.yaml` 的 `APP_VERSION` 后 apply / GitOps 同步。

## 回滚演练

把 `07-rollout.yaml` 两个 analysis step 的 `error-threshold` 临时改为 `"-1"`（`result[0] > -1` 恒真），递增 `APP_VERSION`，apply 并持续打流量：第 1 个 AnalysisRun 即 `Failed`，Rollout 自动 `Degraded`，VS 权重回退 stable 100%。演练结束把阈值改回 `0.05`、版本恢复稳定值并 apply。

## 排查

```bash
kubectl -n tomcat-1 get rollout,analysisrun -o wide
kubectl -n tomcat-1 get analysisrun <name> -o yaml | grep -A6 metricResults
kubectl -n argo-rollouts logs deploy/argo-rollouts --tail=100
kubectl -n tomcat-1 get vs tomcat-1-canary -o yaml
```

- 不要把 `VirtualService` 权重交给 Argo CD selfHeal，否则权重会被还原。
- 网关 Service `tomcat-1-gateway-istio` 的 NodePort `30088` 由 `scripts/deploy.sh` 固定；Istio 重建网关时如重置端口，重跑该脚本即可。
