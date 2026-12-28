# CI/CD 实验路线

当前仓库以**多金丝雀流水线**组织：每条流水线位于 `pipelines/<name>/`，各自维护 `manifests/`、`scripts/`、`app/`（自己的 `Dockerfile` + `index.jsp`）。当前 `tomcat-1` 为**脚本/kubectl 模式**（30088，[说明](../pipelines/tomcat-1/docs/AUTO_CANARY.md)），`tomcat-2` 为 **GitOps 多环境模式**（30089/30092/30091，Argo CD 从 Gitea 同步，[说明](../pipelines/tomcat-2/docs/AUTO_CANARY.md)），`tomcat-4` 为 **Flux + Flagger GitOps 模式**（30093，[说明](../pipelines/tomcat-4/docs/FLAGGER_CANARY.md)），`tomcat-5` 为 **Jenkins CI/CD + Argo Rollouts 模式**（30098，[说明](../pipelines/tomcat-5/docs/JENKINS_CANARY.md)），`tomcat-3` 为**蓝绿发布模式**（30090/30096，[说明](../pipelines/tomcat-3/docs/BLUE_GREEN.md)）。规范见 [PIPELINE-STANDARD.md](PIPELINE-STANDARD.md)。

## 1. 验证应用（以 tomcat-1 为例）

```bash
curl http://10.20.50.151:30088/
kubectl -n tomcat-1 get rollout,svc,virtualservice -o wide
auto-canary tomcat-1 status
auto-canary tomcat-1 traffic 100
```

连续访问页面，可以观察 stable/canary 两个 ReplicaSet 的版本分布。tomcat-2（30089，GitOps）可用 `curl http://10.20.50.151:30089/` 与 `auto-canary tomcat-2 status` 验证；tomcat-3（30090）目前为空目录占位未部署。

## 2. GitOps 同步实验（tomcat-2 样板）

`tomcat-2` 已由 Argo CD Application `tomcat-2` 纳管（Gitea 仓库 `giteaadmin/master151-v3-a-tomcat` 的 `pipelines/tomcat-2/overlays/prod`，automated + selfHeal + prune）；引导与排查见 [argocd/docs/GITOPS.md](../argocd/docs/GITOPS.md)。要点：

- Repository：Gitea `http://10.20.50.151:30085/giteaadmin/master151-v3-a-tomcat.git`（凭据在 Secret `argocd/repo-gitea`）
- Revision：`main`；Path：`pipelines/<name>/manifests`；Destination namespace：`<name>`
- `ignoreDifferences`：必须忽略 `networking.istio.io/VirtualService` 的 `.spec.http[].route[].weight`，否则 selfHeal 会把金丝雀权重还原成 100/0
- 网关 Service `<name>-gateway-istio` 由 Istio 生成、不归 Argo CD 管，NodePort 用 `pipelines/<name>/scripts/bootstrap.sh` 一次性固定

修改 `pipelines/tomcat-2/overlays/prod/kustomization.yaml` 的 `APP_VERSION` 并 push 到 Gitea，Argo CD 自动 Sync 后 Rollout 进入 10% → 分析 → 50% → 分析 → 100%。回滚用 `git revert` + push。

## 3. CI 构建实验

每条流水线自带应用目录 `pipelines/<name>/app/`（`Dockerfile` + `index.jsp`），不再共享仓库根 `app/`：

```bash
# tomcat-1（脚本模式）
docker build -t your-registry/tomcat-1:$(git rev-parse --short HEAD) pipelines/tomcat-1/app
# tomcat-2（GitOps 模式）
docker build -t your-registry/tomcat-2:$(git rev-parse --short HEAD) pipelines/tomcat-2/app
docker push your-registry/tomcat-2:$(git rev-parse --short HEAD)
```

- 脚本模式：把 `pipelines/tomcat-1/manifests/07-rollout.yaml` 的镜像改为构建产物后 `kubectl apply`。
- GitOps 模式：把 `pipelines/tomcat-2/overlays/prod/kustomization.yaml` 的镜像改为构建产物，commit + push 到 Gitea，由 Argo CD 自动同步并触发自动金丝雀。

## 4. 自动金丝雀与回滚

```bash
auto-canary <name> setver v2        # 修改 APP_VERSION 触发自动发布
auto-canary <name> watch 60         # 观察自动推进
auto-canary <name> runs             # 查看 AnalysisRun 的 5xx / P95 采样
auto-canary <name> traffic 100      # 统计入口版本分布
```

分析失败时 Rollout 自动 `Degraded` 并把权重回退到 stable 100%；恢复阈值与版本后重新 apply 即可回到 `Healthy`。

## 4. Flagger 金丝雀实验（tomcat-4）

```bash
cd /root/canary/tomcat-4
bash scripts/deploy.sh                 # 初始化 Canary 并固定 NodePort 30093
auto-canary tomcat-4 status            # 查看 phase / canaryWeight / VirtualService 权重
auto-canary tomcat-4 setver v2         # 改 02-deployment.yaml APP_VERSION，Flagger 自动金丝雀
auto-canary tomcat-4 watch 60
auto-canary tomcat-4 traffic 100       # 访问 http://10.20.50.151:30093/ 统计版本分布
auto-canary tomcat-4 drill v9          # 强制失败演练：连续 5 次判定失败后自动回滚 primary
```

判定口径与 Argo Rollouts 一致（5xx ≤ 5%、P95 ≤ 2000ms，Prometheus `istio-system`），需持续打流量；Flux 资源看 Mission Control（<http://10.20.50.151:30094/>），Flagger 金丝雀看官方 Grafana `Istio Canary` 看板（<http://10.20.50.151:30095/>，`admin/Flagger151`），也可用 `kubectl describe canary` / Event 查看。

## 5. 蓝绿发布实验（tomcat-3 · Argo CD + Argo Rollouts Blue-Green）

```bash
# 1) 一次性引导：创建 Application tomcat-3 + 固定 active 30090 / preview 30096
GITEA_TOKEN=*** bash argocd/scripts/setup-tomcat-3.sh
bash pipelines/tomcat-3/scripts/verify.sh

# 2) 改 pipelines/tomcat-3/manifests/07-rollout.yaml 的 APP_VERSION 并 push 到 Gitea
auto-canary tomcat-3 watch 30           # 观察新旧 RS 与门禁，直到 Paused
auto-canary tomcat-3 status             # active/preview Service 的 selector hash
auto-canary tomcat-3 traffic 20 active  # 线上仍为旧版本
auto-canary tomcat-3 traffic 20 preview # 预览已是新版本
auto-canary tomcat-3 runs               # prePromotionAnalysis 采样

# 3) 人工审批切流 / 放弃预览
auto-canary tomcat-3 promote
auto-canary tomcat-3 abort

# 4) 回滚：改 Git 的 APP_VERSION 并 push（undo 会被 selfHeal 拉回）
# 目标为已知稳定 RS 时秒级切回 active，旧 RS 保留 600s
```

与金丝雀的核心差别：不按权重渐进，active 一次翻转；无需忽略 VirtualService 权重，只需忽略两个 Service 的 `.spec.selector.rollouts-pod-template-hash`。完整演练见 [pipelines/tomcat-3/docs/BLUE_GREEN.md](../pipelines/tomcat-3/docs/BLUE_GREEN.md)。

## 6. Jenkins CI/CD 金丝雀实验（tomcat-5）

```bash
# 1) 一次性：部署 Jenkins 平台（30099，admin/Jenkins151，Job tomcat-5-canary）
bash jenkins/scripts/deploy.sh
bash jenkins/scripts/verify.sh

# 2) 通过 Jenkins 发布：构建不可变镜像 tomcat-5-<git-short-sha> → patch Rollout → 自动金丝雀
auto-canary tomcat-5 jenkins v2 deploy
# 或 Web 控制台 http://10.20.50.151:30099/job/tomcat-5-canary/ → 立即构建

# 3) 观察
auto-canary tomcat-5 status|runs|watch 60|traffic 100
```

Jenkins 负责 Checkout（Gitea）、调用 151 上的 containerd 构建并推送不可变 OCI 镜像、patch Rollout 的 image/APP_VERSION、后台持续打流量等待 `kubectl argo rollouts status`；Argo Rollouts 依据 Prometheus 的 5xx/P95 指标自动 10%→50%→100% 或失败 abort 回滚。详见 [jenkins/docs/JENKINS.md](../jenkins/docs/JENKINS.md) 与 [pipelines/tomcat-5/docs/JENKINS_CANARY.md](../pipelines/tomcat-5/docs/JENKINS_CANARY.md)。
