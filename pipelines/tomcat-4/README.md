# tomcat-4 · Flux GitOps + Flagger 自动金丝雀流水线

master151-v3-a 集群中的第四条金丝雀流水线，用于 **Flux 2.10.2（GitOps）+ Flagger 1.45.0（渐进式发布）** 自动金丝雀与回滚实验，与 Argo CD + Argo Rollouts 方案对照：

- `tomcat-1`：Argo Rollouts · 脚本模式（30088）
- `tomcat-2`：Argo Rollouts · GitOps 多环境（Argo CD，prod 30089 / test 30092 / dev 30091）
- **`tomcat-4`：Flux + Flagger · GitOps 模式（30093）**

两条 GitOps 链路刻意采用不同生态：**Argo CD + Argo Rollouts**（同生态原生搭配） vs **Flux + Flagger**（同生态原生搭配），便于对比。
Git 唯一事实来源复用 151 集群 Gitea 私有仓库 `http://10.20.50.151:30085/giteaadmin/master151-v3-a-tomcat.git`（`main` 分支），凭据 Secret `flux-system/repo-gitea` 从 `argocd/repo-gitea` 复制，token 不进 Git。

## 速查卡

| 项 | 值 |
|---|---|
| 流水线 / 命名空间 | `tomcat-4`（Flux 对象在 `flux-system`） |
| 引擎 | **Flux 2.10.2** + **Flagger 1.45.0**（`istio-system/flagger`，Istio mesh provider） |
| Git 源 | `GitRepository/flux-system` → Gitea `main`；`Kustomization/tomcat-4` → `pipelines/tomcat-4/manifests` |
| 入口 | NodePort **`30093`** → <http://10.20.50.151:30093/> |
| 当前版本 | `v3`（`manifests/02-deployment.yaml` 的 `APP_VERSION`） |
| 纳管对象 | `Canary/tomcat-4`（`targetRef` 指向 `Deployment/tomcat-4`） |
| 流量入口 | Gateway API `tomcat-4-gateway` + 原生 `tomcat-4-gateway-legacy` → Flagger 维护 `VirtualService/tomcat-4` |
| 权重步骤 | `10% → analysis → 20% → … → 50%`（`interval: 30s`、`stepWeight: 10`、`maxWeight: 50`、`threshold: 5`） |
| 自动判定 | 自定义指标 `canary-success-rate` / `canary-p95-latency`（`templateRef` → `MetricTemplate`）查 Prometheus：canary 成功率 ≥ 95%（5xx ≤ 5%）、P95 ≤ 2000ms；连续 5 次失败自动回滚 primary |
| 操作台 | `auto-canary tomcat-4 status|runs|watch|traffic|setver|drill` |

## 目录

```text
tomcat-4/
├── README.md               本速查卡
├── pipeline.env            NAME / NS / NODE_PORT / VERSION / URL / ENGINE / GITOPS / FLUX_VERSION / GITEA_*
├── manifests/
│   ├── 00-namespace.yaml       ns tomcat-4（istio.io/dataplane-mode: ambient）
│   ├── 01-configmap.yaml       页面 index.jsp
│   ├── 02-deployment.yaml      Flagger targetRef（不声明 spec.replicas；发布改 APP_VERSION）
│   ├── 03-gateway.yaml         Gateway API + 原生 Gateway（同一组网关 Pod）
│   ├── 04-metric-templates.yaml  成功率 / P95 两个 MetricTemplate
│   └── 05-canary.yaml          Flagger Canary CR
├── flux/flux-system/
│   ├── gotk-sync.yaml          GitRepository/flux-system + Kustomization/flux-system（Flux 自管理）
│   ├── tomcat-4-kustomization.yaml  Kustomization/tomcat-4（prune: false，force: true）
│   └── kustomization.yaml      kustomize 入口
├── app/                    本流水线自己的应用（Dockerfile + index.jsp）
├── scripts/
│   ├── deploy.sh            一次性引导：flux install → 复制 Gitea Secret → apply 同步源 → 固定 NodePort 30093 → 验证
│   ├── verify.sh            端到端验证（含 Flux 状态）
│   └── auto-canary.sh       操作台（setver/drill 走 Gitea API 提交，Flux 同步）
├── docs/FLAGGER_CANARY.md  方案、与 Argo Rollouts 对照、回滚演练
└── logs/                   操作日志
```

## 快速使用

```bash
cd /root/canary/tomcat-4
bash scripts/deploy.sh                 # 仅首次引导 / 修复 NodePort；日常发布无需执行
auto-canary tomcat-4 status            # 查看 Flux + Canary phase / canaryWeight / VS 权重
auto-canary tomcat-4 watch 60          # 观察自动金丝雀推进
auto-canary tomcat-4 traffic 100       # 打流量统计版本分布
auto-canary tomcat-4 setver v3         # Gitea API 提交 02-deployment.yaml APP_VERSION → Flux 同步 → Flagger 金丝雀
auto-canary tomcat-4 drill v9          # 强制失败演练：临时提门槛 101 发布 v9，自动回滚后恢复门槛与稳定版本
```

也可在 macOS 本地仓库直接改 `manifests/02-deployment.yaml` 的 `APP_VERSION` 并先 pull 后 push 到 Gitea `main`，Flux 在 1 分钟内自动同步。

详细原理与演练说明见 [docs/FLAGGER_CANARY.md](docs/FLAGGER_CANARY.md)。
