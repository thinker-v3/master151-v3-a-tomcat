# Argo Rollouts · master151-v3-a（tomcat-1 自动金丝雀）

按 master181 定型标准目录（`README.md + manifests/ + scripts/ + docs/ + logs/`）适配 151 环境（K8s v1.38.0、Istio 1.32.2 ambient、Prometheus 在 `istio-system`）。

## 速查卡

| 项 | 值 |
|---|---|
| 版本 | Argo Rollouts **v1.8.3**（`quay.io/argoproj/argo-rollouts:v1.8.3`） |
| 命名空间 | `argo-rollouts` |
| CRD | `rollouts` / `analysisruns` / `analysistemplates` / `clusteranalysistemplates` / `experiments.argoproj.io` |
| kubectl 插件 | `/usr/local/bin/kubectl-argo-rollouts`（v1.8.3） |
| 金丝雀入口 | Gateway API `tomcat-1-gateway` + 原生 `tomcat-1-gateway-legacy` → NodePort **`30088`**（原地址不变） |
| 权重控制 | `VirtualService/tomcat-1-canary` 的 `primary` 路由，由 Rollouts Istio provider 改写 |
| 自动判定 | `AnalysisTemplate/tomcat-1-canary-auto`：Prometheus 5xx 率 > 5% 或 P95 > 2000ms 即失败 |
| Rollout 步骤 | `10% → pause 15s → analysis → 50% → pause 15s → analysis → 100%`，失败自动 abort 回滚 |
| 操作台 | 151 上 `/usr/local/bin/auto-canary` 或 `bash argo-rollouts/scripts/auto-canary.sh`（`status/runs/watch/traffic/setver`） |
| 指标源 | `http://prometheus-server.istio-system.svc.cluster.local`；网关 Envoy 上报 `istio_requests_total` |

## 目录结构

```text
argo-rollouts/
├── README.md                   本速查卡
├── manifests/
│   └── rollouts-1.8.3.yaml     官方 install.yaml（原样留存）
├── scripts/
│   ├── prep.sh                 4 节点预拉控制器镜像（走代理）
│   ├── deploy.sh               安装控制器 + kubectl 插件
│   ├── verify.sh               端到端验证
│   ├── deploy-canary.sh        Tomcat-1 切 Rollout + Gateway/VS（固定 30088）
│   └── auto-canary.sh          自动金丝雀操作台
├── docs/
│   ├── INSTALL.md              控制器安装记录
│   └── AUTO_CANARY.md          自动金丝雀方案、指标判定与回滚演练
└── logs/                       安装/切换/验证日志
```

## 常用命令（在 151 上）

```bash
bash argo-rollouts/scripts/verify.sh
bash argo-rollouts/scripts/deploy-canary.sh        # 首次切换或重置网关端口
auto-canary status                                 # Rollout / AnalysisRun / VS 权重 / 版本分布
auto-canary runs                                   # 历次指标采样与结论
auto-canary watch 60                               # 观察自动推进直到 Healthy / Degraded
auto-canary traffic 100                            # 从 30088 发请求统计版本分布
auto-canary setver v2                              # 修改 APP_VERSION 触发自动金丝雀
```
