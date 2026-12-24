# Argo CD · GitOps 纳管（151 集群）

master151-v3-a 集群的 Argo CD v3.6.7（命名空间 `argocd`，NodePort 30082/30083）用于演示 **GitOps 模式**：
把 `pipelines/<name>/manifests` 作为唯一事实来源，由 Argo CD Application 自动同步，与脚本模式的 `tomcat-1` 并存对照。

| 项 | 值 |
|---|---|
| Argo CD UI | <https://10.20.50.151:30083/>（30082 为 HTTP→HTTPS 跳转） |
| 账号 / 密码 | `admin` / `huzhaofeng1234` |
| Gitea（Git 源） | <http://10.20.50.151:30085/> · `giteaadmin` / `Gitea@2026` |
| 演练仓库 | `giteaadmin/master151-v3-a-tomcat`（私有） |
| 已纳管应用 | `tomcat-2`（prod，ns `tomcat-2`，30089）· `tomcat-2-test`（ns `tomcat-2-test`，30092）· `tomcat-2-dev`（ns `tomcat-2-dev`，30091）—— 分别同步 `pipelines/tomcat-2/overlays/{prod,test,dev}` |

## 目录

```text
argocd/
├── README.md                            本说明
├── applications/{tomcat-2,tomcat-2-test,tomcat-2-dev}.yaml  三个环境的 Application 清单
├── manifests/repo-gitea.example.yaml    仓库凭据 Secret 示例（真实 token 不落 Git）
├── scripts/setup-tomcat-2.sh            在 151 上一次性引导（凭据 → Application → 等待 → NodePort）
├── docs/GITOPS.md                       脚本模式 vs GitOps 模式对照与发布/回滚流程
└── logs/
```

## 快速使用

```bash
# 首次引导（在 151 上，需要 Gitea token；token 通过环境变量传入）
GITEA_TOKEN=<token> bash argocd/scripts/setup-tomcat-2.sh

# 查看应用状态
kubectl -n argocd get application tomcat-2
kubectl -n argocd get application tomcat-2 -o jsonpath='{.status.sync.status} {.status.health.status} {.status.sync.revision}{"\n"}'
```

## 模式对照

| 维度 | 脚本模式（`tomcat-1`） | GitOps 模式（`tomcat-2`） |
|---|---|---|
| 下发方式 | `scripts/deploy.sh` → `kubectl apply` | Argo CD Application 自动同步 Git |
| 版本修改 | `auto-canary tomcat-1 setver v2`（直接 patch Rollout） | 改 `07-rollout.yaml` 的 `APP_VERSION` 并 push |
| 漂移处理 | 无（手工维护） | `selfHeal: true` 自动拉回 Git 声明 |
| 删除清理 | 手工 `kubectl delete` | `prune: true` 自动清理 Git 中移除的资源 |
| 权重路由 | 控制器改写 VirtualService | 控制器改写，Argo CD `ignoreDifferences` 忽略 `route[].weight` |
| 回滚 | 改回阈值/版本再 apply，或 `kubectl argo rollouts undo` | `git revert` + push，或 Argo CD 页面 Rollback |
| 网关 NodePort | deploy.sh 内 patch | 一次性 `bootstrap.sh`（Istio 生成的 Service 不归 Argo CD 管） |

详细说明见 [docs/GITOPS.md](docs/GITOPS.md)。
