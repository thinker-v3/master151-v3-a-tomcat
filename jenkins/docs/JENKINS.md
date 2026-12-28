# Jenkins + Argo Rollouts 金丝雀架构说明

## 设计定位

与同集群其余四条流水线形成完整对照：

| 流水线 | 控制面 | 发布机制 | 入口 |
|---|---|---|---|
| `tomcat-1` | 脚本 / kubectl | Argo Rollouts 自动金丝雀（ConfigMap 版本） | 30088 |
| `tomcat-2` | Argo CD + Argo Rollouts | GitOps 多环境（不可变 commit-SHA 镜像） | 30089/30092/30091 |
| `tomcat-3` | Argo CD + Argo Rollouts | 蓝绿发布（active/preview） | 30090/30096 |
| `tomcat-4` | Flux + Flagger | GitOps 金丝雀（MetricTemplate 判定） | 30093 |
| **`tomcat-5`** | **Jenkins + Argo Rollouts** | **CI 构建不可变镜像 → CD 触发金丝雀与回滚** | **30098** |

Jenkins 负责 CI/CD 编排，Argo Rollouts 负责流量权重与 Prometheus 指标判定，Istio ambient 入口网关负责 L7 分流。

## 流水线时序

```text
Gitea main (pipelines/tomcat-5/Jenkinsfile)
   │  Jenkins Job tomcat-5-canary (credentialsId: gitea-cred)
   ▼
[1] Checkout，取 git short sha
   ▼
[2] Build & Push: withCredentials(node151-ssh) 注入私钥 → SSH 到 151 上用 ctr + build-oci.py
    生成 10.20.50.151:30085/giteaadmin/tomcat-images:tomcat-5-<sha>
    （tag 已存在拒绝覆盖，保证不可变）
   ▼
[3] Rollout Canary: Jenkins Pod 内 kubectl patch Rollout image + APP_VERSION
   ▼
[4] Verify & Promote: 后台持续 curl 入口产生 Prometheus 样本；
    kubectl argo rollouts status --timeout=600s 等待 10% → 分析 → 50% → 分析 → 100%
    失败 → post{failure} 执行 kubectl argo rollouts abort 回滚到 stable
```

## 关键实现点

1. **无 Docker daemon 构建镜像**：master151-v3 使用 containerd，Jenkins Pipeline 通过 SSH 把 `build-image.sh`、`build-oci.py`、`app/index.jsp` 传到 151 的 `/tmp/tomcat-5-ci/`，调用 `ctr` 导出基础镜像、追加 JSP 层、导入并推送至 Gitea Registry。构建输入完全来自 Git checkout，不依赖 151 上预先同步的脚本。
2. **凭据不进 Git**：`jenkins/jenkins-credentials` Secret 由 `scripts/deploy.sh` 从 `argocd/repo-gitea` 与 `/root/.ssh/jenkins_tomcat5_ed25519` 生成；`00-bootstrap.groovy` 从环境变量注入为 Jenkins 凭据 `gitea-cred`、`node151-ssh`。
3. **集群访问**：Jenkins Pod 使用 ServiceAccount `jenkins`（ClusterRole `jenkins-canary` 最小权限），宿主机只读挂载 `kubectl` 与 `kubectl-argo-rollouts` 两个静态二进制。
4. **插件预装**：initContainer 用 `jenkins-plugin-manager` 按 `workflow-aggregator git credentials-binding ssh-credentials` 自动解析依赖并下载到 `/var/jenkins_home/plugins`，避免首次向导与人工点选。
5. **指标判定口径**：与 `tomcat-1` 一致，5xx 率 > 5% 或 P95 > 2000ms 即判定失败。必须持续打流量，否则 Prometheus `rate()` 为 NaN 不触发判定；Jenkins 的 `TRAFFIC=true` 参数默认开启后台流量。

## 运维

- 查看构建日志：Jenkins Web `/job/tomcat-5-canary/<build#>/console`。
- 查看 Rollout：`auto-canary tomcat-5 status|runs|watch|traffic`。
- 更新 Jenkins 插件：改 `02-deployment.yaml` 的插件列表并删除 `/root/jenkins_home/plugins/workflow-aggregator.jpi` 后重启 Deployment。
- 备份：`/root/jenkins-home` 是持久化目录，升级前 `cp -a /root/jenkins-home /root/jenkins-home.bak-YYYYMMDD`。
