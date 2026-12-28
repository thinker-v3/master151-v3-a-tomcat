# Jenkins 平台组件（master151-v3）

master151-v3 上的 Jenkins CI/CD 控制面，为 `tomcat-5` 金丝雀流水线提供「构建不可变镜像 → 触发 Rollout → 指标判定 → 失败回滚」的编排能力。

| 项 | 值 |
|---|---|
| 访问地址 | <http://10.20.50.151:30099/> |
| 登录 | `admin` / `Jenkins151` |
| 命名空间 | `jenkins` |
| Pipeline Job | `tomcat-5-canary`（SCM：Gitea `giteaadmin/master151-v3-a-tomcat` `main` → `pipelines/tomcat-5/Jenkinsfile`） |
| 镜像 | `docker.m.daocloud.io/jenkins/jenkins:lts-jdk17` |
| 权限 | ServiceAccount `jenkins` + ClusterRole `jenkins-canary`（仅 CI/CD 所需资源） |
| 持久化 | `hostPath /root/jenkins-home`（固定在 `master151-v3`） |

## 目录

```text
jenkins/
├── README.md                        本速查卡
├── init.groovy.d/00-bootstrap.groovy 首次启动引导：管理员/凭据/Pipeline Job
├── manifests/
│   ├── 00-namespace.yaml
│   ├── 01-rbac.yaml                 ServiceAccount + ClusterRole + Binding
│   ├── 02-deployment.yaml           Jenkins + initContainer 预装插件
│   └── 03-service.yaml              NodePort 30099
├── scripts/
│   ├── deploy.sh                    创建凭据 Secret、引导脚本并部署（在 151 上执行）
│   └── verify.sh                    登录/Job/工具验收
├── docs/JENKINS.md                  架构与运维说明
└── logs/
```

## 安装与验收

```bash
# 在 151 上（本仓库同步到 /root/canary/repo 或传脚本过去）
bash jenkins/scripts/deploy.sh
bash jenkins/scripts/verify.sh
```

## 日常使用

- Web 控制台：<http://10.20.50.151:30099/job/tomcat-5-canary/> → 「立即构建」，参数 `APP_VERSION=vN`、`ACTION=deploy|rollback|status`、`TRAFFIC=true`。
- 命令行：`auto-canary tomcat-5 jenkins v2 deploy` 或 `bash pipelines/tomcat-5/scripts/jenkins-trigger.sh v2 deploy`。
- 详见 [docs/JENKINS.md](docs/JENKINS.md) 与 [pipelines/tomcat-5/README.md](../pipelines/tomcat-5/README.md)。
