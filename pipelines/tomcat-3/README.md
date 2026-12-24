# tomcat-3 · 自动金丝雀流水线

master151-v3-a 集群中的一条 Argo Rollouts 自动金丝雀流水线（命名空间 `tomcat-3`）。

> **状态：仅保留目录占位，未部署。** 集群中已删除 `tomcat-3` 命名空间与 30090 入口，当前不需要做金丝雀；需要启用时按下方命令部署即可。

## 速查卡

| 项 | 值 |
|---|---|
| 流水线 / 命名空间 | `tomcat-3` |
| 入口 | NodePort **`30090`** → <http://10.20.50.151:30090/> |
| 当前版本 | `v1`（`manifests/07-rollout.yaml` 的 `APP_VERSION`） |
| 部署状态 | 未部署（仅目录占位） |
| Rollout | `tomcat-3`（3 副本，Argo Rollouts v1.8.3） |
| 入口网关 | Gateway API `tomcat-3-gateway` + 原生 `tomcat-3-gateway-legacy` → Service `tomcat-3-gateway-istio` |
| 权重路由 | `VirtualService/tomcat-3-canary`（`primary` 路由，由 Rollouts Istio provider 改写） |
| 自动判定 | `AnalysisTemplate/tomcat-3-canary-auto`：5xx 率 > 5% 或 P95 > 2000ms 即失败回滚 |
| 发布步骤 | `10% → pause 15s → analysis → 50% → pause 15s → analysis → 100%` |

## 目录

```text
tomcat-3/
├── README.md               本速查卡
├── pipeline.env            流水线参数（NAME / NS / NODE_PORT / VERSION / URL）
├── manifests/              Kubernetes 清单（命名空间/ConfigMap/Service/Gateway/VS/Rollout/AnalysisTemplate）
├── scripts/
│   ├── deploy.sh           部署 / 重配整条流水线（固定 NodePort 30090）
│   ├── verify.sh           端到端验证
│   └── auto-canary.sh      操作台（status/runs/watch/traffic/setver）
├── docs/
│   └── AUTO_CANARY.md      本流水线的方案与回滚演练说明
└── logs/                   操作日志
```

## 常用命令（在 151 上，仓库根目录执行）

```bash
# 首次部署 / 重配
bash pipelines/tomcat-3/scripts/deploy.sh
bash pipelines/tomcat-3/scripts/verify.sh

# 自动金丝雀操作台
auto-canary tomcat-3 status
auto-canary tomcat-3 runs
auto-canary tomcat-3 watch 60
auto-canary tomcat-3 traffic 100
auto-canary tomcat-3 setver v2     # 改 APP_VERSION 触发自动金丝雀

# 或直接执行目录内脚本
bash pipelines/tomcat-3/scripts/auto-canary.sh status
```

## 日常发布

1. 修改 `manifests/07-rollout.yaml` 的 `APP_VERSION`（如 `v1` → 新版本），同步更新 `pipeline.env` 的 `VERSION`。
2. 提交并推送（先 pull 再 push）；在 151 上 `kubectl apply -f pipelines/tomcat-3/manifests/07-rollout.yaml` 或由 GitOps 同步。
3. 观察自动推进：`auto-canary tomcat-3 watch 60`。

详细原理与回滚演练见 [docs/AUTO_CANARY.md](docs/AUTO_CANARY.md)。
