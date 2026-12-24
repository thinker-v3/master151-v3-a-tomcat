# master151-v3-a-tomcat · 多金丝雀流水线仓库

master151-v3-a 集群（K8s v1.38.0 / Istio 1.32.2 ambient / 151–154）上的 **Argo Rollouts 自动金丝雀流水线**仓库。
一条流水线 = 一个命名空间 + 一个 Rollout + 一个 Gateway 入口（固定 NodePort）+ Prometheus 自动判定，目录自包含、可由模板一键生成。

## 流水线清单

| 流水线 | 命名空间 | 入口 | 当前版本 | 状态 | 目录 |
|---|---|---|---|---|---|
| `tomcat-1` | `tomcat-1` | <http://10.20.50.151:30088/> | `v2` | 已部署 · 自动金丝雀已验证 | [pipelines/tomcat-1](pipelines/tomcat-1/README.md) |
| `tomcat-2` | `tomcat-2` | <http://10.20.50.151:30089/> | `v1` | 仅目录占位 · 未部署 | [pipelines/tomcat-2](pipelines/tomcat-2/README.md) |
| `tomcat-3` | `tomcat-3` | <http://10.20.50.151:30090/> | `v1` | 仅目录占位 · 未部署 | [pipelines/tomcat-3](pipelines/tomcat-3/README.md) |

> 当前仅 `tomcat-1` 在集群中运行自动金丝雀；`tomcat-2`、`tomcat-3` 只在仓库保留目录（清单/脚本可按需部署），集群中对应命名空间与 NodePort 30089/30090 已删除。

## 目录规范

```text
master151-v3-a-tomcat/
├── README.md                    本总览与流水线索引
├── app/                         公共示例应用（Dockerfile + index.jsp，供 CI 构建自定义镜像）
├── argo-rollouts/               平台组件：Argo Rollouts 控制器安装（集群级，只需一次）
│   ├── README.md · manifests/rollouts-1.8.3.yaml · scripts/{prep,deploy,verify}.sh
│   └── docs/INSTALL.md · logs/
├── pipelines/                   金丝雀流水线（一条流水线一个目录，目录名=流水线名）
│   ├── _template/               新流水线模板（占位符 __NAME__/__NODE_PORT__/__VERSION__）
│   ├── tomcat-1/                已部署运行
│   ├── tomcat-2/                仅目录占位（未部署）
│   └── tomcat-3/                仅目录占位（未部署）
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
├── scripts/           deploy.sh · verify.sh · auto-canary.sh
├── docs/AUTO_CANARY.md
└── logs/
```

> `02` 号位保留给历史基线 Deployment（仅 `pipelines/tomcat-1/baseline/02-deployment.yaml` 留存，勿 apply）。

## 快速开始

### 1. 新建一条流水线并部署

```bash
# 生成目录（name / nodePort / 初始版本）
bash scripts/new-pipeline.sh tomcat-4 30091 v1
# 提交推送到 Gitee/GitHub（先 pull 再 push）

# 同步到 151 并部署
scp -r pipelines/tomcat-4 root@10.20.50.151:/root/canary/tomcat-4
ssh root@10.20.50.151 'bash /root/canary/tomcat-4/scripts/deploy.sh'
```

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
- 各流水线说明：[pipelines/tomcat-1](pipelines/tomcat-1/README.md)；[tomcat-2](pipelines/tomcat-2/README.md)、[tomcat-3](pipelines/tomcat-3/README.md) 仅目录占位
