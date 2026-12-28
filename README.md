# master151-v3-a-tomcat · 多金丝雀流水线仓库

master151-v3-a 集群（K8s v1.38.0 / Istio 1.32.2 ambient / 151–154）上的 **Argo Rollouts 自动金丝雀流水线**仓库。
一条流水线 = 一个命名空间 + 一个 Rollout + 一个 Gateway 入口（固定 NodePort）+ Prometheus 自动判定，目录自包含、可由模板一键生成。

## 流水线清单

| 流水线 | 命名空间 | 入口 | 当前版本 | 状态 | 目录 |
|---|---|---|---|---|---|
| `tomcat-1` | `tomcat-1` | <http://10.20.50.151:30088/> | `v2` | 已部署 · 自动金丝雀已验证 | [pipelines/tomcat-1](pipelines/tomcat-1/README.md) |
| `tomcat-2` | `tomcat-2-prod` | <http://10.20.50.151:30089/> | `v5` | 已部署 · **GitOps 模式（Argo CD 纳管，不可变 commit-SHA 镜像）** | [pipelines/tomcat-2](pipelines/tomcat-2/README.md) |
| `tomcat-3` | `tomcat-3` | <http://10.20.50.151:30090/>（preview `30096`） | `v1` | 已部署 · **蓝绿发布（Argo CD + Argo Rollouts Blue-Green）** | [pipelines/tomcat-3](pipelines/tomcat-3/README.md) |
| `tomcat-4` | `tomcat-4` | <http://10.20.50.151:30093/> | `v3` | 已部署 · **Flux + Flagger 1.45.0 GitOps 金丝雀** | [pipelines/tomcat-4](pipelines/tomcat-4/README.md) |
| `tomcat-5` | `tomcat-5` | <http://10.20.50.151:30098/> | `v3` | 已部署 · **Jenkins CI/CD + Argo Rollouts 金丝雀（不可变镜像 `tomcat-5-394bf983`）** | [pipelines/tomcat-5](pipelines/tomcat-5/README.md) |

> 同一集群并存四条金丝雀链路 + 一条蓝绿链路，便于按变更风险对照选型：**`tomcat-1` = Argo Rollouts 脚本模式**（`deploy.sh` + `auto-canary setver` 直接 patch，30088）；**`tomcat-2` = Argo CD + Argo Rollouts GitOps 多环境金丝雀**（Argo CD 同步 `pipelines/tomcat-2/overlays/{prod,test,dev}`，30089/30092/30091）；**`tomcat-4` = Flux + Flagger GitOps 金丝雀**（Flux 2.10.2 从 Gitea `main` 同步静态清单，Flagger `Canary` + `MetricTemplate` 判定与流量切换，30093）；**`tomcat-5` = Jenkins CI/CD + Argo Rollouts 金丝雀**（Jenkins Job `tomcat-5-canary` 构建不可变 commit-SHA 镜像并 patch Rollout，Argo Rollouts 指标判定与自动回滚，30098；Jenkins 控制台 30099）；**`tomcat-3` = Argo CD + Argo Rollouts 蓝绿发布（Blue-Green）**（active 30090 / preview 30096，prePromotionAnalysis 门禁 + 人工 promote，整批切换与秒级回退）。可观测界面见 [cluster-ui](cluster-ui/README.md)：Flux Mission Control（30094）+ Flagger Grafana Istio Canary 看板（30095）。

## 目录规范

```text
master151-v3-a-tomcat/
├── README.md                    本总览与流水线索引
├── argo-rollouts/               平台组件：Argo Rollouts 控制器安装（集群级，只需一次）
│   ├── README.md · manifests/rollouts-1.8.3.yaml · scripts/{prep,deploy,verify}.sh
│   └── docs/INSTALL.md · logs/
├── argocd/                      平台组件：GitOps 纳管（Application tomcat-2、Gitea 仓库凭据引导）
│   ├── README.md · applications/tomcat-2.yaml · manifests/repo-gitea.example.yaml
│   ├── scripts/setup-tomcat-2.sh
│   └── docs/GITOPS.md · logs/
├── cluster-ui/                  平台组件：Flux / Flagger Web UI（30094 / 30095）
│   ├── README.md · flux-operator-ui.yaml · flagger-grafana.yaml
├── jenkins/                     平台组件：Jenkins CI/CD 控制面（30099，Job tomcat-5-canary）
│   ├── README.md · init.groovy.d/00-bootstrap.groovy
│   ├── manifests/{00-namespace,01-rbac,02-deployment,03-service}.yaml
│   └── scripts/{deploy,verify}.sh · docs/JENKINS.md · logs/
├── pipelines/                   金丝雀流水线（一条流水线一个目录，目录名=流水线名）
│   ├── _template/               新流水线模板（占位符 __NAME__/__NODE_PORT__/__VERSION__）
│   ├── tomcat-1/                已部署 · 脚本/kubectl 模式
│   ├── tomcat-2/                已部署 · GitOps 模式（Argo CD 纳管）
│   ├── tomcat-3/                已部署 · 蓝绿发布（Argo CD + Argo Rollouts Blue-Green）
│   ├── tomcat-4/                已部署 · Flux GitOps + Flagger 自动金丝雀
│   └── tomcat-5/                已部署 · Jenkins CI/CD + Argo Rollouts 金丝雀
├── scripts/
│   ├── new-pipeline.sh          从模板生成新流水线
│   └── auto-canary              151 上多流水线统一操作台（安装到 /usr/local/bin/auto-canary）
└── docs/
    ├── PIPELINE-STANDARD.md     命名/端口/目录/脚本规范
    └── CICD.md                  实验与操作说明
```

每条流水线目录结构固定：

```text
pipelines/<name>/
├── README.md          速查卡（参数、入口、目录、常用命令）
├── pipeline.env       参数：NAME / NS / NODE_PORT / VERSION / URL
├── manifests/         00-namespace 01-configmap 03-service 04-canary-services
│                      05-gateway 06-virtualservice 07-rollout 08-analysis-template
├── app/               本流水线自己的应用（Dockerfile + index.jsp，供该流水线 CI 构建自定义镜像）
├── scripts/           deploy.sh · verify.sh · auto-canary.sh（GitOps 流水线用 bootstrap.sh 替代 deploy.sh）
├── docs/AUTO_CANARY.md
└── logs/
```

> `02` 号位保留给历史基线 Deployment（仅 `pipelines/tomcat-1/baseline/02-deployment.yaml` 留存，勿 apply）。
> 应用文件按流水线隔离：`pipelines/<name>/app/`（由模板 `pipelines/_template/app/` 生成），不再共享仓库根 `app/`；改哪条流水线的应用就改哪条自己的 `app/`。

## 快速开始

### 1. 新建一条流水线并部署

```bash
# 生成目录（name / nodePort / 初始版本）；tomcat-1~5 已占用，30097 为 Kiali gzip 反代，新流水线换名并先登记端口
bash scripts/new-pipeline.sh tomcat-6 30098 v1
# 提交推送到 Gitee/GitHub（先 pull 再 push）

# 同步到 151 并部署
scp -r pipelines/tomcat-6 root@10.20.50.151:/root/canary/tomcat-6
ssh root@10.20.50.151 'bash /root/canary/tomcat-6/scripts/deploy.sh'
```

### 1b. GitOps 模式（以 tomcat-2 为样板）

```bash
# 一次性：Gitea 建私有仓库 giteaadmin/master151-v3-a-tomcat 并推送 main；
# 151 上执行（token 走环境变量，不入 Git）
GITEA_TOKEN=<token> bash argocd/scripts/setup-tomcat-2.sh
# 日常发布：改 pipelines/tomcat-2/overlays/prod/kustomization.yaml 的 APP_VERSION 并 push 到 Gitea，
# Argo CD 自动同步 → Rollout 自动金丝雀；观察 auto-canary tomcat-2 watch 60
```

详见 [argocd/README.md](argocd/README.md) 与 [argocd/docs/GITOPS.md](argocd/docs/GITOPS.md)。

### 2. 首次准备（集群级，仅一次）

```bash
bash argo-rollouts/scripts/prep.sh      # 4 节点预拉控制器镜像（走代理）
bash argo-rollouts/scripts/deploy.sh    # 安装 Argo Rollouts v1.8.3 控制器 + kubectl 插件
bash argo-rollouts/scripts/verify.sh
```

### 3. 日常操作（在 151 上）

```bash
auto-canary list                  # 列出全部流水线
auto-canary tomcat-1 status       # Rollout / AnalysisRun / VS 权重 / ReplicaSet
auto-canary tomcat-1 watch 60     # 观察自动推进
auto-canary tomcat-1 runs         # 指标采样与结论
auto-canary tomcat-1 traffic 100  # 入口打流量统计版本分布
auto-canary tomcat-1 setver v3    # 改 APP_VERSION，触发自动金丝雀
```

操作台脚本来源 `scripts/auto-canary`，安装与流水线同步方式见 [docs/PIPELINE-STANDARD.md](docs/PIPELINE-STANDARD.md)。

## 文档

- 流水线规范：[docs/PIPELINE-STANDARD.md](docs/PIPELINE-STANDARD.md)
- 控制器安装：[argo-rollouts/docs/INSTALL.md](argo-rollouts/docs/INSTALL.md)
- 实验路线：[docs/CICD.md](docs/CICD.md)
- GitOps 平台：[argocd/README.md](argocd/README.md) · [argocd/docs/GITOPS.md](argocd/docs/GITOPS.md)
- Flux / Flagger Web UI：[cluster-ui/README.md](cluster-ui/README.md)（Flux Mission Control `30094` · Flagger Grafana `30095` `admin/Flagger151`）
- Jenkins 平台：[jenkins/README.md](jenkins/README.md)（`30099` `admin/Jenkins151` · Job `tomcat-5-canary`）· [jenkins/docs/JENKINS.md](jenkins/docs/JENKINS.md)
- 流水线说明：[pipelines/tomcat-1](pipelines/tomcat-1/README.md)（Argo Rollouts 脚本模式）· [pipelines/tomcat-2](pipelines/tomcat-2/README.md)（Argo CD + Argo Rollouts GitOps 多环境金丝雀）· [pipelines/tomcat-3](pipelines/tomcat-3/README.md)（Argo CD + Argo Rollouts 蓝绿发布）· [pipelines/tomcat-4](pipelines/tomcat-4/README.md)（Flux + Flagger GitOps 金丝雀）· [pipelines/tomcat-5](pipelines/tomcat-5/README.md)（Jenkins CI/CD + Argo Rollouts 金丝雀）
