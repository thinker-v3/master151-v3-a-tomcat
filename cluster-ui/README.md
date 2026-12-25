# 集群 GitOps / 金丝雀 Web UI（151）

Flux 与 Flagger 官方控制器本身都没有内置 Web 控制台，这里采用 Flux 官方生态的主推组合，在 151 集群内自托管两套界面，与已有的 Argo CD（30082）、Argo Rollouts Dashboard（3100）、Kiali（30081）形成完整对照。

| 界面 | 地址 | 登录 | 用途 |
|---|---|---|---|
| **Flux Operator · Mission Control** | <http://10.20.50.151:30094/> | 免登录（匿名只读） | 展示集群内 Flux 资源（GitRepository / Kustomization / FluxReport）、控制器状态、协调事件与依赖拓扑 |
| **Flagger 官方 Grafana（Istio Canary）** | <http://10.20.50.151:30095/> | `admin` / `Flagger151` | `Istio Canary` 看板（19 panels）：primary / canary 的请求率、错误率、延迟与权重变化 |

## 部署清单

```bash
kubectl apply -f cluster-ui/flux-operator-ui.yaml     # gitops-ui 命名空间，NodePort 30094
kubectl apply -f cluster-ui/flagger-grafana.yaml      # istio-system 命名空间，NodePort 30095
```

- `flux-operator-ui.yaml`：由 `oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator`（v0.65.0）渲染，开启内嵌 Web（9080），固定调度到 `master151-v3` 并使用 `hostNetwork`；镜像 `ghcr.io/controlplaneio-fluxcd/flux-operator:v0.65.0`。
- `flagger-grafana.yaml`：由 `flagger/grafana`（chart 1.7.0 / Grafana 7.3.4）渲染，数据源指向 `http://prometheus-server.istio-system:80`，内置 `Istio Canary` / `Envoy Canary` / `AppMesh Canary` 看板；镜像改走 `docker.m.daocloud.io/grafana/grafana:7.3.4`（151 直连 Docker Hub 不通），同样固定到 `master151-v3` + `hostNetwork`。

## 关键设计说明

1. **不迁移 Flux 管理权**：只安装 Flux Operator 以获得 Mission Control Web UI，**不创建 `FluxInstance`**。原有 `flux install` 的 4 个控制器（source / kustomize / helm / notification）和 `GitRepository/flux-system`、`Kustomization/flux-system`、`Kustomization/tomcat-4` 保持不变，Operator 仅只读观测。
2. **避开 `flux-system` 默认入站拒绝策略**：`flux install` 自带 `allow-egress` NetworkPolicy 对 `flux-system` 全部 Pod 拒绝外部入站，因此把两个 UI 分别放在 `gitops-ui` 与 `istio-system`，并固定到 `master151-v3` + `hostNetwork`（151 到其他 worker 的 Pod IP 存在 VXLAN 不通问题，hostNetwork 直接走主机网络栈稳定可达）。
3. **Flagger 侧的可视化边界**：Flagger 没有独立 Web 控制台，官方方案是 Prometheus 指标 + Grafana 看板；`flagger_canary_status` / `flagger_canary_weight` / `flagger_canary_metric_analysis` 等指标均可直接查询。

## 常用验证

```bash
curl http://10.20.50.151:30094/api/v1/resources   # Mission Control 看到的 Flux 资源
curl -u admin:Flagger151 http://10.20.50.151:30095/api/search
flux get kustomizations -n flux-system
kubectl -n tomcat-4 get canary tomcat-4
```
