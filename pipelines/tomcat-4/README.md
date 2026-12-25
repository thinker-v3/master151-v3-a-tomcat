# tomcat-4 · Flagger 自动金丝雀流水线（脚本/kubectl 模式）

master151-v3-a 集群中的第四条金丝雀流水线，用于 **Flagger 1.45.0** 自动金丝雀与回滚实验，与 Argo Rollouts 方案对照：

- `tomcat-1`：Argo Rollouts · 脚本模式（30088）
- `tomcat-2`：Argo Rollouts · GitOps 多环境（prod 30089 / test 30092 / dev 30091）
- **`tomcat-4`：Flagger · 脚本模式（30093）**

## 速查卡

| 项 | 值 |
|---|---|
| 流水线 / 命名空间 | `tomcat-4` |
| 引擎 | **Flagger 1.45.0**（`istio-system/flagger`，Istio mesh provider） |
| 入口 | NodePort **`30093`** → <http://10.20.50.151:30093/> |
| 当前版本 | `v2`（`manifests/02-deployment.yaml` 的 `APP_VERSION`） |
| 纳管对象 | `Canary/tomcat-4`（`targetRef` 指向 `Deployment/tomcat-4`） |
| 流量入口 | Gateway API `tomcat-4-gateway` + 原生 `tomcat-4-gateway-legacy` → Flagger 维护 `VirtualService/tomcat-4` |
| 权重步骤 | `10% → analysis → 20% → … → 50%`（`interval: 30s`、`stepWeight: 10`、`maxWeight: 50`、`threshold: 5`） |
| 自动判定 | 自定义指标 `canary-success-rate` / `canary-p95-latency`（`templateRef` → `MetricTemplate`）查 Prometheus：canary 成功率 ≥ 95%（5xx ≤ 5%）、P95 ≤ 2000ms；连续 5 次失败自动回滚 primary |
| 操作台 | `auto-canary tomcat-4 status|runs|watch|traffic|setver|drill` |

## 目录

```text
tomcat-4/
├── README.md               本速查卡
├── pipeline.env            NAME / NS / NODE_PORT / VERSION / URL / ENGINE
├── manifests/
│   ├── 00-namespace.yaml       ns tomcat-4（istio.io/dataplane-mode: ambient）
│   ├── 01-configmap.yaml       页面 index.jsp
│   ├── 02-deployment.yaml      Flagger targetRef（发布时改这里 APP_VERSION）
│   ├── 03-gateway.yaml         Gateway API + 原生 Gateway（同一组网关 Pod）
│   ├── 04-metric-templates.yaml  成功率 / P95 两个 MetricTemplate
│   └── 05-canary.yaml          Flagger Canary CR
├── app/                    本流水线自己的应用（Dockerfile + index.jsp）
├── scripts/
│   ├── deploy.sh            apply 清单 → 等待 Initialized → 固定 NodePort 30093 → 验证
│   ├── verify.sh            端到端验证
│   └── auto-canary.sh       操作台（status/runs/watch/traffic/setver/drill）
├── docs/FLAGGER_CANARY.md  方案、与 Argo Rollouts 对照、回滚演练
└── logs/                   操作日志
```

## 快速使用

```bash
cd /root/canary/tomcat-4
bash scripts/deploy.sh                 # 首次部署或改版本后执行
auto-canary tomcat-4 status            # 查看 Canary phase / canaryWeight / VS 权重
auto-canary tomcat-4 watch 60          # 观察自动金丝雀推进
auto-canary tomcat-4 traffic 100       # 打流量统计版本分布
auto-canary tomcat-4 setver v2         # 改 02-deployment.yaml APP_VERSION 并触发自动金丝雀
auto-canary tomcat-4 drill v9          # 强制失败演练：连续 5 次判定失败后 Flagger 自动回滚
```

详细原理与演练说明见 [docs/FLAGGER_CANARY.md](docs/FLAGGER_CANARY.md)。
