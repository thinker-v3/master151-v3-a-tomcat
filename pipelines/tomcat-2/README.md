# tomcat-2 · 自动金丝雀流水线（GitOps 模式 · 多环境 dev/test/prod）

master151-v3-a 集群中的第二条 Argo Rollouts 自动金丝雀流水线（基线资源名 `tomcat-2`）。
与 `tomcat-1` 的**脚本/kubectl 模式**不同，`tomcat-2` 由 **Argo CD** 从 Git 持续同步（selfHeal + prune），
并按主流 Kustomize 标准拆分为 **`base/`（环境无关）+ `overlays/{dev,test,prod}`（环境差异）**。

## 环境矩阵

| 环境 | 命名空间 | 入口（NodePort） | 副本 | 当前版本 | Argo CD Application | Kustomize 路径 |
|---|---|---|---|---|---|---|
| **prod** | `tomcat-2` | <http://10.20.50.151:30089/> | 3 | `v2` | `tomcat-2` | `pipelines/tomcat-2/overlays/prod` |
| **test** | `tomcat-2-test` | <http://10.20.50.151:30092/> | 2 | `v2` | `tomcat-2-test` | `pipelines/tomcat-2/overlays/test` |
| **dev** | `tomcat-2-dev` | <http://10.20.50.151:30091/> | 1 | `v2` | `tomcat-2-dev` | `pipelines/tomcat-2/overlays/dev` |

> 环境差异只有：命名空间、副本数、`APP_VERSION`、`APP_ENV`、网关 NodePort（脚本 `ENV=<env>` 决定）。
> 其余（Gateway/VS/Service 名、Rollout 策略、AnalysisTemplate、金丝雀步骤）三环境共用 `base/`。

## 目录

```text
tomcat-2/
├── README.md               本速查卡
├── pipeline.env            流水线参数与环境矩阵（NS / NodePort / 副本 / 版本）
├── base/                   kustomize base：环境无关清单 00~08（Namespace/ConfigMap/Service/Gateway/VS/Rollout/AnalysisTemplate）
├── overlays/
│   ├── prod/kustomization.yaml   prod overlay（ns tomcat-2，3 副本，APP_ENV=prod）
│   ├── test/kustomization.yaml   test overlay（ns tomcat-2-test，2 副本，APP_ENV=test）
│   └── dev/kustomization.yaml    dev overlay（ns tomcat-2-dev，1 副本，APP_ENV=dev）
├── app/                    本流水线自己的应用（Dockerfile + index.jsp）
├── scripts/
│   ├── env.sh              环境解析（ENV=dev|test|prod → NS / NODE_PORT / URL / APP_ARGO）
│   ├── bootstrap.sh        一次性：按环境固定网关 NodePort（30089/30092/30091）并验证
│   ├── verify.sh           环境端到端验证（ENV=dev|test|prod）
│   └── auto-canary.sh      操作台（ENV=dev|test|prod，setver 在 GitOps 下拒绝执行）
├── docs/
│   └── AUTO_CANARY.md      方案与回滚演练说明
└── logs/                   操作日志
```

渲染检查（在 151 或任意有 kubectl 的机器）：`kubectl kustomize pipelines/tomcat-2/overlays/dev`。

## 首次引导（已完成后无需重复）

1. 推送 main 到 Gitea，确认 Argo CD 仓库凭据 `argocd/repo-gitea` 存在。
2. `GITEA_TOKEN=*** bash argocd/scripts/setup-tomcat-2.sh`：应用 3 个 Application 并按环境跑 `bootstrap.sh` 固定 NodePort。

## 日常发布（GitOps：改 Git 即发布）

1. 只改目标环境：`overlays/<env>/kustomization.yaml` 的 `APP_VERSION` patch（同时更新 `pipeline.env` 的 `<ENV>_VERSION`）。
2. `git commit` + 推送（先 `pull --rebase`）到 Gitea、Gitee、GitHub。
3. Argo CD 约 3 分钟内自动 Sync 对应 Application → Rollout 自动金丝雀 `10% → analysis → 50% → analysis → 100%`。

```bash
ENV=dev  auto-canary tomcat-2 status     # 或 auto-canary tomcat-2 dev status
ENV=test auto-canary tomcat-2 watch 60
ENV=prod auto-canary tomcat-2 runs
ENV=prod auto-canary tomcat-2 traffic 100
```

## 回滚

- GitOps 回滚 = `git revert` 坏提交并 push，Argo CD 同步回旧 overlay；或在 Argo CD 页面 `tomcat-2-<env>` 执行 Rollback。
- 不要直接 `kubectl patch/apply`：`selfHeal: true` 会把集群状态拉回 Git 声明；`auto-canary.sh setver` 已禁用。

详细原理与演练见 [docs/AUTO_CANARY.md](docs/AUTO_CANARY.md)；Argo CD 侧见 [argocd/README.md](../../argocd/README.md)。
