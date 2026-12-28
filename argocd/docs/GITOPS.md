# GitOps 模式说明（tomcat-2）

## 1. 架构

```text
本地/仓库 Git ──push──▶ Gitea (10.20.50.151:30085)
                              │  Argo CD repo-server 拉取（Secret argocd/repo-gitea）
                              ▼
                     Argo CD Application tomcat-2-prod
                     path: pipelines/tomcat-2/overlays/prod
                     syncPolicy: automated + selfHeal + prune
                              │  apply
                              ▼
                   tomcat-2-prod 命名空间（Rollout/Service/Gateway/VS/AnalysisTemplate）
                              │  Rollout 控制器改写 VS 权重
                              ▼
                    入口 http://10.20.50.151:30089/（NodePort 由 bootstrap.sh 固定）
```

- Git 仓库：Gitea `giteaadmin/master151-v3-a-tomcat`（私有），分支 `main`；同一份提交也会推到 Gitee/GitHub 备份。
- 凭据：`argocd/repo-gitea` Secret（`type=git`，username `giteaadmin`，password 为 Gitea 访问令牌），只在集群内，不入 Git。
- Application 清单：[`argocd/applications/tomcat-2-prod.yaml`](../applications/tomcat-2-prod.yaml)；命名规范见 [`pipelines/tomcat-2/docs/NAMING.md`](../../pipelines/tomcat-2/docs/NAMING.md)。
- `ignoreDifferences`：只忽略 `VirtualService` 的 `.spec.http[].route[].weight`，因为该字段由 Argo Rollouts 控制器动态改写；忽略后 Argo CD 不会把金丝雀权重当漂移重置回 100/0。

## 2. 一次性引导（已完成后无需重复）

```bash
# 1) 151 上执行（token 由环境变量传入）
GITEA_TOKEN=<token> bash argocd/scripts/setup-tomcat-2.sh
# 脚本做三件事：创建/更新 Secret repo-gitea → apply Application tomcat-2-prod → 等待 Synced/Healthy
# 2) 脚本最后会调用 pipelines/tomcat-2/scripts/bootstrap.sh 固定网关 NodePort 30089
```

> Istio 由 Gateway API Gateway 自动生成的 `tomcat-2-gateway-istio` Service 不归 Argo CD 管理，NodePort 需一次性 patch；
> 若 Istio 重建网关导致端口变化，重跑 `bash pipelines/tomcat-2/scripts/bootstrap.sh`。

## 3. 发布新版本（Git 即发布源）

```bash
# 1) 改应用代码并 push 到 Gitea → 在 151 上 build-image.sh 生成不可变 tag <app>-<git-short-sha>
#    再改 pipelines/tomcat-2/overlays/prod/kustomization.yaml 的 image / BUILD_SHA / APP_VERSION
#    同步改 pipelines/tomcat-2/pipeline.env 的 VERSION / PROD_VERSION
# 2) 提交并推送（先 pull --rebase）
git add pipelines/tomcat-2 && git commit -m "release(tomcat-2): v4 <sha>"
git pull --rebase gitee main && git push gitee main && git push github main
git push gitea-url main   # Gitea 为 Argo CD 的源，必须推送
# 3) 约 3 分钟内 Argo CD 自动 Sync（默认轮询）；之后 Rollout 自动金丝雀 10% → 50% → 100%
auto-canary tomcat-2 watch 60      # 在 151 上观察
auto-canary tomcat-2 runs
auto-canary tomcat-2 traffic 100
```

- 与脚本模式区别：**不要**执行 `kubectl apply` 或 `auto-canary tomcat-2 setver`；`auto-canary.sh` 的 `setver` 在 GitOps 模式下直接报错提示改 Git。
- 也可在 Argo CD 页面点 Refresh 立即触发检查。
- Argo CD Application 的 `.status.sync.revision` 会显示当前同步的 commit。

## 4. 回滚

- **Git 回滚**（推荐）：`git revert <坏提交>` 并 push（含 Gitea），Argo CD 自动同步旧版本，Rollout 检测到模板回旧即恢复。
- **Argo CD 页面回滚**：Applications → `tomcat-2-prod` → History and Rollback 选择上一版本（会写入 Git 外的历史版本，下次 Git 变更可能再对齐）。
- 自动金丝雀判定失败：Rollout 自动 `Degraded` 并把 VS 权重回退 stable 100%，但 Rollout 模板仍是新版本；把 Git 版本改回稳定值并 push，Argo CD 同步后恢复 `Healthy`。

## 5. 演练：规则失败自动回滚

1. 在 `07-rollout.yaml` 两个 analysis step 把 `error-threshold` 改为 `"-1"`（恒失败），`APP_VERSION` 改成新版本（如 `v9`）。
2. commit + push 到 Gitea，同时持续打流量：`while true; do curl -s -o /dev/null --max-time 3 http://10.20.50.151:30089/; done &`。
3. 观察 `auto-canary tomcat-2 watch 60`：AnalysisRun `Failed` → Rollout `Degraded` → VS 权重回 stable 100%。
4. 演练结束：`git revert` 或改回 `error-threshold: "0.05"` 与稳定版本，push，等待恢复 `Healthy`。

## 6. 排查

```bash
kubectl -n argocd get application tomcat-2-prod -o yaml | grep -A20 'status:'
kubectl -n argocd logs deploy/argocd-application-controller --tail=100
kubectl -n argocd logs deploy/argocd-repo-server --tail=100
kubectl -n argocd get secret repo-gitea -o jsonpath='{.data.url}' | base64 -d
kubectl -n tomcat-2-prod get rollout,analysisrun,vs,gateway -o wide
```

常见问题：
- `ComparisonError` / `authentication required`：Gitea 仓库凭据错误或 token 失效，更新 `repo-gitea` Secret。
- Application 一直 `Progressing`：Gateway/Service 未就绪或 `ignoreDifferences` 缺失导致 VirtualService 权重漂移（检查 Argo CD 的 diff）。
- 入口 30089 无响应：`kubectl -n tomcat-2-prod get svc tomcat-2-gateway-istio` 看 NodePort 是否被 Istio 重建重置，重跑 `bootstrap.sh`。
