# tomcat-2 · 自动金丝雀流水线（GitOps 模式 · Argo CD 管理）

master151-v3-a 集群中的第二条 Argo Rollouts 自动金丝雀流水线（命名空间 `tomcat-2`）。
与 `tomcat-1` 的**脚本/kubectl 模式**不同，`tomcat-2` 由 **Argo CD Application `tomcat-2`** 从 Git 持续同步（selfHeal + prune），
用于对照学习两种纳管模式。平台侧说明见 [argocd/README.md](../../argocd/README.md)。

## 速查卡

| 项 | 值 |
|---|---|
| 流水线 / 命名空间 | `tomcat-2` |
| 纳管模式 | **GitOps**：Argo CD Application `tomcat-2` → Gitea `giteaadmin/master151-v3-a-tomcat` 的 `pipelines/tomcat-2/manifests` |
| 入口 | NodePort **`30089`** → <http://10.20.50.151:30089/> |
| 当前版本 | `v2`（`manifests/07-rollout.yaml` 的 `APP_VERSION`） |
| Rollout | `tomcat-2`（3 副本，Argo Rollouts v1.8.3） |
| 入口网关 | Gateway API `tomcat-2-gateway` + 原生 `tomcat-2-gateway-legacy` → Service `tomcat-2-gateway-istio` |
| 权重路由 | `VirtualService/tomcat-2-canary`（`primary` 路由，由 Rollouts Istio provider 改写，Argo CD 已忽略权重差异） |
| 自动判定 | `AnalysisTemplate/tomcat-2-canary-auto`：5xx 率 > 5% 或 P95 > 2000ms 即失败回滚 |
| 发布步骤 | `10% → pause 15s → analysis → 50% → pause 15s → analysis → 100%` |

## 目录

```text
tomcat-2/
├── README.md               本速查卡
├── pipeline.env            流水线参数（NAME / NS / NODE_PORT / VERSION / URL）
├── manifests/              Kubernetes 清单（Git 是唯一事实来源，由 Argo CD 同步）
├── app/                    本流水线自己的应用（Dockerfile + index.jsp，供 CI 构建自定义镜像）
├── scripts/
│   ├── bootstrap.sh        一次性：固定网关 NodePort 30089 + 验证（Argo CD 管不到的动作）
│   ├── verify.sh           端到端验证
│   └── auto-canary.sh      操作台（status/runs/watch/traffic；setver 在 GitOps 模式下拒绝执行）
├── docs/
│   └── AUTO_CANARY.md      本流水线的方案与回滚演练说明
└── logs/                   操作日志
```

> 本目录**没有** `deploy.sh`：清单不通过 `kubectl apply` 下发，直接 patch/apply 会被 Argo CD `selfHeal` 还原。

## 首次引导（已完成后无需重复）

1. 仓库推送到 Gitea，确认 Argo CD 仓库凭据 `argocd/repo-gitea` 存在（见 `argocd/scripts/setup-tomcat-2.sh`）。
2. 应用 `argocd/applications/tomcat-2.yaml`，等 Application `Synced + Healthy`。
3. 在 151 上执行 `bash pipelines/tomcat-2/scripts/bootstrap.sh`，把 Istio 自动生成的 `tomcat-2-gateway-istio` 固定为 NodePort `30089`。

## 日常发布（GitOps：改 Git 即发布）

1. 修改 `manifests/07-rollout.yaml` 的 `APP_VERSION`（如 `v1` → `v2`），同步更新 `pipeline.env` 的 `VERSION`。
2. `git commit` 并推送（先 `pull --rebase` 再 push）到 Gitea。
3. Argo CD 检测到 Git 变化自动 Sync（约 3 分钟内或手动 Refresh），Rollout 检测到 Pod 模板变化即开始自动金丝雀。
4. 在 151 上观察：`auto-canary tomcat-2 watch 60`；或看 Argo CD 页面 `http://10.20.50.151:30083/` → Applications → `tomcat-2`。

```bash
auto-canary tomcat-2 status
auto-canary tomcat-2 runs
auto-canary tomcat-2 watch 60
auto-canary tomcat-2 traffic 100
```

## 回滚

- GitOps 回滚 = `git revert` 到上一个稳定版本并 push，Argo CD 同步后 Rollout 回到旧模板；或 Argo CD 页面对 Application 执行 Rollback/History。
- 自动判定失败时，Rollout 自动 `Degraded` 且 VirtualService 权重回退 stable 100%，此时把 Git 中版本改回稳定值并 push 即可恢复 `Healthy`。
- 不要直接 `kubectl patch` / `kubectl apply`：`selfHeal: true` 会立刻把集群状态拉回 Git 声明。

详细原理与回滚演练见 [docs/AUTO_CANARY.md](docs/AUTO_CANARY.md)。
