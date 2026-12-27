# tomcat-3 · 蓝绿发布流水线（Blue-Green · Argo CD GitOps）

与 tomcat-1/2/4 的**金丝雀按权重渐进**不同，tomcat-3 是**蓝绿整批切换**：新版本先起一套完整 Pod 挂 `preview`，通过门禁与人工验收后一次切流，回滚也是一次 selector 翻转。

## 参数速查

| 项 | 值 |
|---|---|
| 命名空间 / Rollout | `tomcat-3` / `tomcat-3` |
| active 入口 | <http://10.20.50.151:30090/> → Service `tomcat-3-active`（线上） |
| preview 入口 | <http://10.20.50.151:30096/> → Service `tomcat-3-preview`（切流前验收） |
| 当前版本 | `v1` |
| Argo CD Application | `tomcat-3` → `pipelines/tomcat-3/manifests` |
| 策略 | `blueGreen`：autoPromotionEnabled=false + prePromotionAnalysis（5xx≤5%、P95≤2000ms）+ scaleDownDelaySeconds=600 |

## 目录

```text
tomcat-3/
├── pipeline.env                     active/preview NodePort 与版本
├── manifests/
│   ├── 00-namespace.yaml            ns tomcat-3（sync-wave -1 + ambient）
│   ├── 01-configmap.yaml            index.jsp（显示策略/版本/Pod/Node）
│   ├── 03-service.yaml              tomcat-3 稳定标识
│   ├── 04-active-preview-services.yaml  tomcat-3-active / tomcat-3-preview
│   ├── 05-gateway.yaml              active 与 preview 两套 Gateway API + Istio Gateway
│   ├── 06-virtualservice.yaml       两条 VS 固定 100% 指向各自 Service（无权重）
│   ├── 07-rollout.yaml              blueGreen 策略 + APP_VERSION（发版只改这里）
│   └── 08-analysis-template.yaml    preview 门禁指标
├── app/                             本流水线 Dockerfile + index.jsp
├── scripts/{bootstrap,verify,auto-canary}.sh
├── docs/BLUE_GREEN.md               方案与演练
└── logs/
```

## 日常发布

1. 改 `manifests/07-rollout.yaml` 的 `APP_VERSION`（及 `pipeline.env` 的 `VERSION`）并 push 到 Gitea。
2. Argo CD 自动 Sync → Argo Rollouts 起新 RS 挂 `preview` → `prePromotionAnalysis` 自动判定。
3. 验收 preview：`auto-canary tomcat-3 traffic 20 preview` 或打开 <http://10.20.50.151:30096/>。
4. 通过则人工切流：`auto-canary tomcat-3 promote`；放弃则 `auto-canary tomcat-3 abort`。

```bash
auto-canary tomcat-3 status                 # Rollout 阶段 / active-preview selector hash
auto-canary tomcat-3 runs                   # 门禁 AnalysisRun 采样
auto-canary tomcat-3 watch 30               # 观察至 Paused（等待人工 promote）
auto-canary tomcat-3 traffic 20 active      # active 入口版本分布
auto-canary tomcat-3 traffic 20 preview     # preview 入口版本分布
auto-canary tomcat-3 promote                # 审批切流（一次性切换 active）
auto-canary tomcat-3 abort                  # 放弃预览（active 保持旧版）
```

## 回滚

1. Git 是唯一事实来源：把 `07-rollout.yaml` 的 `APP_VERSION` 改回并 push。若目标版本是已知稳定 RS，Argo Rollouts 直接秒级切回 active（旧 RS 在 `scaleDownDelaySeconds=600` 保留期内）；否则走一次反向蓝绿预览 + `promote`。不要单独执行 `kubectl argo rollouts undo`——会被 Argo CD `selfHeal` 拉回 Git 中的版本。
2. 已过保留期：`git revert` 发版提交并 push，走一次完整蓝绿预览后 promote 回旧版本。

详细演练见 [docs/BLUE_GREEN.md](docs/BLUE_GREEN.md)。
