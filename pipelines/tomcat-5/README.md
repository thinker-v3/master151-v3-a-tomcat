# tomcat-5 · Jenkins CI/CD + Argo Rollouts 自动金丝雀流水线

master151-v3-a 集群中的第 5 条金丝雀流水线（命名空间 `tomcat-5`），以 **Jenkins 作为 CI/CD 编排引擎**：Jenkins 从 Gitea 拉取代码、构建不可变 OCI 镜像并推送内网 Registry、patch Rollout 触发自动金丝雀，Argo Rollouts 依据 Prometheus 指标自动推进或 abort 回滚。

## 速查卡

| 项 | 值 |
|---|---|
| 流水线 / 命名空间 | `tomcat-5` |
| 入口 | NodePort **`30098`** → <http://10.20.50.151:30098/> |
| 当前版本 | `v3`（不可变镜像 `tomcat-5-394bf983`，Jenkins #5 SUCCESS） |
| Jenkins | <http://10.20.50.151:30099/>（`admin / Jenkins151`）· Job `tomcat-5-canary` |
| 镜像 | `10.20.50.151:30085/giteaadmin/tomcat-images:tomcat-5-<git-short-sha>`（不可变） |
| Rollout | `tomcat-5`（3 副本，Argo Rollouts v1.8.3） |
| 入口网关 | Gateway API `tomcat-5-gateway` + 原生 `tomcat-5-gateway-legacy` → Service `tomcat-5-gateway-istio` |
| 权重路由 | `VirtualService/tomcat-5-canary`（`primary` 路由，由 Rollouts Istio provider 改写） |
| 自动判定 | `AnalysisTemplate/tomcat-5-canary-auto`：5xx 率 > 5% 或 P95 > 2000ms 即失败回滚 |
| 发布步骤 | `10% → pause 15s → analysis → 50% → pause 15s → analysis → 100%` |

## 目录

```text
tomcat-5/
├── README.md                 本速查卡
├── pipeline.env              流水线参数（NAME / NS / NODE_PORT / VERSION / URL / JENKINS_*）
├── Jenkinsfile               Jenkins Pipeline 定义（由 Job tomcat-5-canary 从 Gitea 加载）
├── manifests/                Kubernetes 清单（命名空间/ConfigMap/Service/Gateway/VS/Rollout/AnalysisTemplate）
├── app/                      本流水线应用（Dockerfile + index.jsp，用于构建不可变镜像）
├── scripts/
│   ├── deploy.sh             部署 / 重配整条流水线（固定 NodePort 30098）
│   ├── build-image.sh        151 上构建并推送不可变镜像（由 Jenkins 调用）
│   ├── build-oci.py          containerd OCI 镜像层构建器
│   ├── jenkins-trigger.sh    通过 Jenkins API 触发构建并等待结果
│   ├── verify.sh             端到端验证
│   └── auto-canary.sh        操作台（status/runs/watch/traffic/setver/jenkins）
├── docs/JENKINS_CANARY.md    方案、发布与回滚演练说明
└── logs/                     操作日志
```

## 常用命令（在 151 上，仓库根目录执行）

```bash
# 首次部署 / 重配
bash pipelines/tomcat-5/scripts/deploy.sh
bash pipelines/tomcat-5/scripts/verify.sh

# 通过 Jenkins 发布（构建不可变镜像 + 自动金丝雀）
auto-canary tomcat-5 jenkins v2 deploy
# 或 Jenkins Web：http://10.20.50.151:30099/job/tomcat-5-canary/ → 立即构建

# 自动金丝雀操作台
auto-canary tomcat-5 status
auto-canary tomcat-5 runs
auto-canary tomcat-5 watch 60
auto-canary tomcat-5 traffic 100
auto-canary tomcat-5 setver v2      # 仅改 APP_VERSION（不重建镜像），触发自动金丝雀
```

## 日常发布

1. 修改 `pipelines/tomcat-5/app/index.jsp`（可选）并更新 `APP_VERSION`；提交并推送到 Gitea `main`（先 pull 再 push）。
2. 在 Jenkins 控制台触发 `tomcat-5-canary`，参数 `APP_VERSION=vN`、`ACTION=deploy`、`TRAFFIC=true`。
3. Jenkins 构建 `tomcat-5-<sha>` 不可变镜像并 patch Rollout；观察 `auto-canary tomcat-5 watch 60` 或 Jenkins 控制台日志。
4. 失败时 Jenkins 与 Rollouts 自动 abort 回滚到 stable；也可执行 `auto-canary tomcat-5 jenkins vN rollback` 手动回滚。

详细原理与演练见 [docs/JENKINS_CANARY.md](docs/JENKINS_CANARY.md) 与 [jenkins/docs/JENKINS.md](../../jenkins/docs/JENKINS.md)。
