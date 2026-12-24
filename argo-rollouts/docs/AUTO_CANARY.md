# Tomcat-1 自动金丝雀发布（Argo Rollouts + Istio + Prometheus）

## 架构与选型说明（结合 master151-v3-a 当前环境）

本集群是 **Istio 1.32.2 ambient**，已有 Prometheus（`istio-system` 命名空间 `prometheus-server:80`）、Argo CD、Flagger。采用与 master181 一致的 **Argo Rollouts v1.8.3 原生 Istio provider**：

- 外部流量入口：Gateway API `Gateway/tomcat-1-gateway`（`gatewayClassName: istio`，`networking.istio.io/service-type: NodePort`）拉起网关 Pod 与 Service，固定 NodePort **30088**，保持 `http://10.20.50.151:30088/` 不变。
  - ambient 的 waypoint 只处理网格内客户端请求，外部 NodePort 流量会绕过 waypoint，所以入口统一走 Istio 网关。
- 权重路由：同一组网关 Pod 再被 Istio 原生 `Gateway/tomcat-1-gateway-legacy` 选中，`VirtualService/tomcat-1-canary` 绑定该网关，Argo Rollouts 原生 `trafficRouting.istio.virtualServices` 改写 `primary` 路由权重（无需安装 Gateway API 插件）。
- 版本分桶：`Service/tomcat-1-stable`、`Service/tomcat-1-canary`（selector 只有 `app=tomcat-1`），Rollouts 控制器自动追加 `rollouts-pod-template-hash` 区分稳定/金丝雀 ReplicaSet。
- 指标判定：网关 Envoy 上报 `istio_requests_total` 与 `istio_request_duration_milliseconds_bucket`（带 `destination_service_name=tomcat-1-canary/stable`），由 Prometheus 提供查询。

## 自动判定规则

模板 `manifests/08-analysis-template.yaml`（`tomcat-1-canary-auto`）：

| 指标 | PromQL | 默认阈值 | 失败条件 |
|---|---|---|---|
| `canary-5xx-rate` | canary 服务 5xx 请求率 | `0.05`（5%） | `result[0] > 0.05` |
| `canary-p95-latency` | canary 服务 P95 延迟（ms） | `2000 ms` | `result[0] > 2000` |

采样：`initialDelay: 10s`、`interval: 10s`、`count: 3`、`failureLimit: 0`，每档约 30 秒。阈值通过 Rollout `analysis` step 的 `args` 传入，便于演练调整。

> 注意：分母 `or vector(1)`、分子 `or vector(0)`，无流量时 `rate()` 为 NaN，比较不成立会判成功。因此**演练期间必须持续打流量**（`auto-canary.sh traffic` 或后台循环）。

## Rollout 步骤（7 步，全自动）

```
setWeight 10 → pause 15s → analysis（5xx/P95）→ setWeight 50 → pause 15s → analysis → setWeight 100
```

任一 analysis 失败 → Rollout 自动 `Degraded` 并把 VirtualService 权重回到 stable 100%，无需人工 abort。

## 日常发布

1. 修改 `manifests/07-rollout.yaml` 中 `APP_VERSION`（如 `v1` → `v2`）。
2. 提交并推送（先 pull 再 push）；在 151 上 `kubectl apply -f manifests/07-rollout.yaml` 或由 GitOps 同步。
3. 观察自动推进：

```bash
bash argo-rollouts/scripts/auto-canary.sh status
bash argo-rollouts/scripts/auto-canary.sh runs
bash argo-rollouts/scripts/auto-canary.sh watch 60
bash argo-rollouts/scripts/auto-canary.sh traffic 100
```

## 回滚演练（验证自动判定有效）

把 `07-rollout.yaml` 两个 analysis step 的 `error-threshold` 临时改为 `"-1"`（`result[0] > -1` 恒真），同时递增 `APP_VERSION`，apply 并持续打流量。第 1 个 AnalysisRun 即 `Failed`，Rollout 自动 `Degraded`，VS 权重回退到 stable 100%。演练结束把阈值改回 `0.05`、版本恢复稳定值并 apply。

## 排查

```bash
kubectl -n tomcat-1 get rollout,analysisrun -o wide
kubectl -n tomcat-1 get analysisrun <name> -o yaml | grep -A6 metricResults
kubectl -n argo-rollouts logs deploy/argo-rollouts --tail=100
kubectl -n tomcat-1 get vs tomcat-1-canary -o yaml
curl -s --data-urlencode 'query=istio_requests_total' http://10.106.94.64/api/v1/query
```

- 不要把 `VirtualService` 权重交给 Argo CD selfHeal，否则权重会被还原。
- 网关 Service `tomcat-1-gateway-istio` 的 NodePort 30088 由 `deploy-canary.sh` 固定；Istio 控制器重建网关时如重置端口，重跑该脚本即可。
