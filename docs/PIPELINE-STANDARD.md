# 金丝雀流水线规范（master151-v3-a-tomcat）

## 1. 命名规范

| 对象 | 规则 | 示例 |
|---|---|---|
| 流水线名 / 目录名 | `<name>`：小写字母/数字/连字符，与命名空间同名 | `tomcat-1`、`tomcat-2`、`tomcat-3` |
| 命名空间 | 与流水线名一致，标签 `istio.io/dataplane-mode: ambient` | `tomcat-2` |
| Rollout | 与流水线名一致 | `tomcat-2` |
| Service | `<name>`（ClusterIP 标识）、`<name>-stable`、`<name>-canary` | `tomcat-2-stable` |
| Gateway | Gateway API `<name>-gateway` + Istio 原生 `<name>-gateway-legacy` | `tomcat-2-gateway` |
| 网关 Service | 控制器生成 `<name>-gateway-istio`（NodePort 由 deploy.sh 固定） | 端口 `30089` |
| VirtualService | `<name>-canary`（`primary` 路由） | `tomcat-2-canary` |
| AnalysisTemplate | `<name>-canary-auto` | `tomcat-2-canary-auto` |
| ConfigMap | `<name>-root` | `tomcat-2-root` |
| 统一标签 | `app: <name>`；Namespace 额外 `app.kubernetes.io/part-of: master151-v3-a-tomcat` | — |

## 2. 端口与流水线登记

NodePort 全局唯一，新流水线先在此登记再创建：

| 流水线 | NodePort | 入口 | 版本 | 状态 |
|---|---|---|---|---|
| tomcat-1 | 30088 | <http://10.20.50.151:30088/> | v2 | 已部署运行 |
| tomcat-2 | 30089 | <http://10.20.50.151:30089/> | v2 | 已部署 · GitOps 模式（Argo CD Application `tomcat-2` 纳管） |
| tomcat-3 | 30090（preview `30096`） | <http://10.20.50.151:30090/> | v1 | 已部署 · 蓝绿发布（Argo CD + Argo Rollouts Blue-Green） |
| tomcat-4 | 30093 | <http://10.20.50.151:30093/> | v3 | 已部署 · Flux + Flagger 1.45.0 GitOps 金丝雀 |
| tomcat-5 | 30098 | <http://10.20.50.151:30098/> | v3 | 已部署 · Jenkins CI/CD + Argo Rollouts 金丝雀（Jenkins 控制台 `30099`） |

> 蓝绿预览入口固定 `30096`（`pipelines/tomcat-3/pipeline.env` 的 `PREVIEW_NODE_PORT`，由 `bootstrap.sh` 校验空闲后固定）。

已占用端口：30081 Kiali、30082/30083 Argo CD、30085/30086 Gitea、30094 Flux Mission Control、30095 Flagger Grafana、30097 Kiali gzip 反代、30099 Jenkins、31234 Hubble UI、32124 tomcat-1 网关 15021。
下一个可用建议值：`30100` 起递增。

## 3. 目录规范（每条流水线必须齐全）

```text
pipelines/<name>/
├── README.md            必填：速查卡（入口/版本/清单/命令）
├── pipeline.env         必填：NAME / NS / NODE_PORT / VERSION / URL，脚本只从这里取参
├── manifests/
│   ├── 00-namespace.yaml          命名空间 + ambient 标签
│   ├── 01-configmap.yaml          index.jsp（页面展示版本/Pod/节点）
│   ├── 03-service.yaml            <name>（ClusterIP 稳定标识）
│   ├── 04-canary-services.yaml    <name>-stable / <name>-canary
│   ├── 05-gateway.yaml            Gateway API + 原生 Gateway
│   ├── 06-virtualservice.yaml     <name>-canary（primary 路由 100/0）
│   ├── 07-rollout.yaml            Rollout（10%→pause→analysis→50%→…→100%）
│   └── 08-analysis-template.yaml  5xx>5% 或 P95>2000ms 判失败
├── app/                 本流水线自己的应用（Dockerfile + index.jsp），供该流水线 CI 构建自定义镜像
├── scripts/
│   ├── deploy.sh         部署/重配整条流水线（含固定 NodePort）
│   ├── verify.sh         端到端验证（状态/权重/入口版本分布）
│   └── auto-canary.sh    操作台 status|runs|watch|traffic|setver
├── docs/AUTO_CANARY.md   本流水线方案、发布与回滚演练
└── logs/                 操作与验证日志
```

- 编号 `02` 预留给历史基线 Deployment（仅 tomcat-1 归档于 `baseline/`，其余流水线不需要）。
- 平台组件（控制器安装）放 `argo-rollouts/`、GitOps 引导放 `argocd/`，**不要**放任何单条流水线逻辑。
- 流水线之间不共享清单与应用：每条流水线各自维护 `manifests/` 与 `app/`（`Dockerfile` + `index.jsp`），不在仓库根放共享 `app/`，改一条不影响其他流水线。

## 3.1 两种纳管模式（同集群并存对照）

| 维度 | 脚本模式（样板 `tomcat-1`） | GitOps 模式（样板 `tomcat-2`） |
|---|---|---|
| 清单下发 | `scripts/deploy.sh` 在 151 上 `kubectl apply` | Argo CD Application（`argocd/applications/<name>.yaml`）从 Gitea `pipelines/<name>/manifests` 自动同步 |
| 版本发布 | 改 `07-rollout.yaml` 后 apply，或 `auto-canary <name> setver vN` 直接 patch Rollout | 改 Git 中 `07-rollout.yaml` 的 `APP_VERSION` 并 push（含 Gitea），Argo CD 自动 Sync |
| 漂移/删除 | 手工维护 | `selfHeal: true` + `prune: true` 自动对齐与清理 |
| 权重路由 | 控制器改写 VirtualService | 同左；Application 必须配 `ignoreDifferences` 忽略 `.spec.http[].route[].weight` |
| 网关 NodePort | `deploy.sh` 内 patch 网关 Service | `scripts/bootstrap.sh` 一次性 patch（Istio 生成的 Service 不归 Argo CD 管） |
| 回滚 | 改回后 apply / `kubectl argo rollouts undo` | `git revert` + push，或 Argo CD 页面 Rollback |
| 目录差异 | 含 `scripts/deploy.sh` | 无 `deploy.sh`，用 `scripts/bootstrap.sh`；`00-namespace.yaml` 带 `argocd.argoproj.io/sync-wave: "-1"`；`auto-canary.sh setver` 拒绝执行并提示改 Git |

GitOps 流水线的引导步骤：Gitea 建仓库并推送 → `GITEA_TOKEN=<token> bash argocd/scripts/setup-tomcat-2.sh`（或手工创建 Secret `argocd/repo-gitea` 并 `kubectl apply -f argocd/applications/<name>.yaml`）→ `bash pipelines/<name>/scripts/bootstrap.sh`。详见 [argocd/docs/GITOPS.md](../argocd/docs/GITOPS.md)。

## 3.2 Flagger 模式（样板 `tomcat-4`）

`tomcat-4` 使用 Flagger 1.45.0（`istio-system/flagger`，mesh provider=istio），与 Argo Rollouts 两条流水线对照：

- 清单：`00-namespace`、`01-configmap`、`02-deployment`（targetRef 模板）、`03-gateway`、`04-metric-templates`（成功率/P95）、`05-canary`（Canary CR）。
- 部署：`bash pipelines/tomcat-4/scripts/deploy.sh`；发布：`auto-canary tomcat-4 setver vN`（改 `02-deployment.yaml` 的 `APP_VERSION` 并 apply）；演练：`auto-canary tomcat-4 drill vN`。
- Flagger 自动创建 `-primary`/`-canary` Deployment、三个 Service 与 `VirtualService/tomcat-4`；网关 Service `tomcat-4-gateway-istio` 的 NodePort 30093 由 `deploy.sh` 固定。
- Web UI：Flux Mission Control（30094，免登录）与 Flagger 官方 Grafana `Istio Canary` 看板（30095，`admin/Flagger151`）；CLI 状态用 `kubectl get/describe canary` 或 `auto-canary tomcat-4 status|runs|watch`。详见 [cluster-ui/README.md](../cluster-ui/README.md) 与 [pipelines/tomcat-4/docs/FLAGGER_CANARY.md](../pipelines/tomcat-4/docs/FLAGGER_CANARY.md)。

## 3.3 蓝绿模式（样板 `tomcat-3`）

`tomcat-3` 使用 Argo CD + Argo Rollouts `strategy.blueGreen`，与金丝雀形成发布策略对照：

- 清单：`pipelines/tomcat-3/manifests/`，`04-active-preview-services.yaml` 定义 `active`/`preview` 两个 Service，`05-gateway.yaml` 定义两套入口网关（30090 / 30096），`06-virtualservice.yaml` 固定 100% 指向各自 Service，`07-rollout.yaml` 为蓝绿策略与 `APP_VERSION`，`08-analysis-template.yaml` 为 preview 门禁指标。
- 流程：改 `07-rollout.yaml` 的 `APP_VERSION` 并 push → Argo CD 同步 → 新 RS 挂 preview → `prePromotionAnalysis` 判定 → 通过后 `Paused` 等人工 `auto-canary tomcat-3 promote`；失败自动 abort，active 不受影响。
- `autoPromotionEnabled: false`、`scaleDownDelaySeconds: 600`（旧 RS 保留 10 分钟便于秒级回退）；Git 是目标版本与策略的事实来源，`promote/abort` 是运行时审批闸门。
- Application `argocd/applications/tomcat-3.yaml` 只需忽略两个 Service 的 `.spec.selector.rollouts-pod-template-hash`，**不需要**忽略 VirtualService 权重（蓝绿不改权重）。详见 [pipelines/tomcat-3/docs/BLUE_GREEN.md](../pipelines/tomcat-3/docs/BLUE_GREEN.md)。

## 4. 新增流水线流程

```bash
# 1) 生成（在本地仓库根目录，tomcat-1~5 已占用；新流水线换名并登记端口）
bash scripts/new-pipeline.sh tomcat-6 30100 v1
# 2) 检查并更新本文件与根 README 的流水线清单
# 3) 提交推送（先 pull 再 push）
# 4) 同步到 151 并部署
scp -r pipelines/tomcat-6 root@10.20.50.151:/root/canary/tomcat-6
ssh root@10.20.50.151 'bash /root/canary/tomcat-6/scripts/deploy.sh'
# 5) 验证
ssh root@10.20.50.151 'bash /root/canary/tomcat-6/scripts/verify.sh'
```

`new-pipeline.sh` 会自动校验名称/端口合法性、替换占位符并检查是否有残留占位符。

## 5. 发布与回滚约定

- 版本发布：改 `manifests/07-rollout.yaml` 的 `APP_VERSION` 与 `pipeline.env` 的 `VERSION`，apply/GitOps 同步即自动金丝雀。
- 阈值在 Rollout analysis step 的 `args` 中传入（`error-threshold` 默认 `0.05`、`latency-threshold` 默认 `2000`）。
- 失败自动 abort：Rollout `Degraded`，VS 权重回 stable 100%，恢复阈值与版本后重新 apply 回到 `Healthy`。
- 演练必须持续打流量，否则 `rate()` 为 NaN 不触发失败判定。
- 不要把 `VirtualService` 权重交给 Argo CD selfHeal（GitOps 流水线在 Application 里用 `ignoreDifferences` 忽略 `route[].weight`）。

## 6. 操作台

`scripts/auto-canary` 安装到 151 的 `/usr/local/bin/auto-canary`，按 `/root/canary/<name>/pipeline.env` 发现流水线：

```bash
auto-canary list
auto-canary <name> status|runs|watch [N]|traffic [N]|setver <vN>
# Flagger 流水线（tomcat-4）额外支持 drill <vN>（强制失败自动回滚演练）
# 蓝绿流水线（tomcat-3）额外支持 promote / abort / traffic [N] preview
# Jenkins 流水线（tomcat-5）额外支持 jenkins [vN] [deploy|rollback|status]
```

部署流水线时同步更新操作台与脚本：

```bash
ssh root@10.20.50.151 'mkdir -p /root/canary'
scp scripts/auto-canary root@10.20.50.151:/usr/local/bin/auto-canary
scp -r pipelines/tomcat-6 root@10.20.50.151:/root/canary/tomcat-6
```
