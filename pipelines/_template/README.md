# __NAME__ · 自动金丝雀流水线

master151-v3-a 集群中的一条 Argo Rollouts 自动金丝雀流水线（命名空间 `__NAME__`）。

## 速查卡

| 项 | 值 |
|---|---|
| 流水线 / 命名空间 | `__NAME__` |
| 入口 | NodePort **`__NODE_PORT__`** → <__URL__> |
| 当前版本 | `__VERSION__`（`manifests/07-rollout.yaml` 的 `APP_VERSION`） |
| Rollout | `__NAME__`（3 副本，Argo Rollouts v1.8.3） |
| 入口网关 | Gateway API `__NAME__-gateway` + 原生 `__NAME__-gateway-legacy` → Service `__NAME__-gateway-istio` |
| 权重路由 | `VirtualService/__NAME__-canary`（`primary` 路由，由 Rollouts Istio provider 改写） |
| 自动判定 | `AnalysisTemplate/__NAME__-canary-auto`：5xx 率 > 5% 或 P95 > 2000ms 即失败回滚 |
| 发布步骤 | `10% → pause 15s → analysis → 50% → pause 15s → analysis → 100%` |

## 目录

```text
__NAME__/
├── README.md               本速查卡
├── pipeline.env            流水线参数（NAME / NS / NODE_PORT / VERSION / URL）
├── manifests/              Kubernetes 清单（命名空间/ConfigMap/Service/Gateway/VS/Rollout/AnalysisTemplate）
├── app/                    本流水线自己的应用（Dockerfile + index.jsp，供 CI 构建自定义镜像）
├── scripts/
│   ├── deploy.sh           部署 / 重配整条流水线（固定 NodePort __NODE_PORT__）
│   ├── verify.sh           端到端验证
│   └── auto-canary.sh      操作台（status/runs/watch/traffic/setver）
├── docs/
│   └── AUTO_CANARY.md      本流水线的方案与回滚演练说明
└── logs/                   操作日志
```

## 常用命令（在 151 上，仓库根目录执行）

```bash
# 首次部署 / 重配
bash pipelines/__NAME__/scripts/deploy.sh
bash pipelines/__NAME__/scripts/verify.sh

# 自动金丝雀操作台
auto-canary __NAME__ status
auto-canary __NAME__ runs
auto-canary __NAME__ watch 60
auto-canary __NAME__ traffic 100
auto-canary __NAME__ setver v2     # 改 APP_VERSION 触发自动金丝雀

# 或直接执行目录内脚本
bash pipelines/__NAME__/scripts/auto-canary.sh status
```

## 日常发布

1. 修改 `manifests/07-rollout.yaml` 的 `APP_VERSION`（如 `__VERSION__` → 新版本），同步更新 `pipeline.env` 的 `VERSION`。
2. 提交并推送（先 pull 再 push）；在 151 上 `kubectl apply -f pipelines/__NAME__/manifests/07-rollout.yaml` 或由 GitOps 同步。
3. 观察自动推进：`auto-canary __NAME__ watch 60`。

详细原理与回滚演练见 [docs/AUTO_CANARY.md](docs/AUTO_CANARY.md)。
