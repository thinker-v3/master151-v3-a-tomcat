# Argo Rollouts 控制器（平台组件 · master151-v3-a）

集群级控制器，**所有金丝雀流水线共用**，只需安装一次。单条流水线的清单与操作脚本在 `pipelines/<name>/`，不放在本目录。

## 速查卡

| 项 | 值 |
|---|---|
| 版本 | Argo Rollouts **v1.8.3**（`quay.io/argoproj/argo-rollouts:v1.8.3`） |
| 命名空间 | `argo-rollouts` |
| 官方清单 | `manifests/rollouts-1.8.3.yaml`（原样留存） |
| CRD | `rollouts` / `analysisruns` / `analysistemplates` / `clusteranalysistemplates` / `experiments.argoproj.io` |
| kubectl 插件 | `/usr/local/bin/kubectl-argo-rollouts`（v1.8.3） |
| 指标 Service | `argo-rollouts-metrics:8090`（ClusterIP） |

## 目录

```text
argo-rollouts/
├── README.md                 本说明
├── manifests/rollouts-1.8.3.yaml
├── scripts/
│   ├── prep.sh               4 节点预拉控制器镜像（走代理）
│   ├── deploy.sh             安装控制器 + kubectl 插件
│   └── verify.sh             控制器/CRD/插件/指标 Service 就绪检查
├── docs/INSTALL.md           安装记录与说明
└── logs/
```

## 安装（在 151 上执行，仅首次）

```bash
bash argo-rollouts/scripts/prep.sh
bash argo-rollouts/scripts/deploy.sh
bash argo-rollouts/scripts/verify.sh
```

流水线部署与发布操作见仓库根 [README.md](../README.md) 与 [docs/PIPELINE-STANDARD.md](../docs/PIPELINE-STANDARD.md)。
