# tomcat-5 Jenkins 金丝雀发布说明

## 架构

```text
Gitea main ──(SCM checkout)──> Jenkins Job tomcat-5-canary
                                   │
           withCredentials(node151-ssh) 注入私钥 → SSH 到 151 构建 OCI 镜像
                                   │  push 10.20.50.151:30085/giteaadmin/tomcat-images:tomcat-5-<sha>
                                   ▼
                        kubectl patch Rollout image/APP_VERSION
                                   ▼
                    Argo Rollouts 10% → AnalysisTemplate → 50% → AnalysisTemplate → 100%
                                   │  失败：自动 abort 回滚到 stable
                                   ▼
                     Istio Gateway (NodePort 30098) + VirtualService 权重分流
```

## 首次安装

```bash
# 1. 安装 Jenkins 平台（含凭据 Secret、插件、Pipeline Job）
bash jenkins/scripts/deploy.sh
bash jenkins/scripts/verify.sh

# 2. 部署 tomcat-5 基础资源（初始镜像 tomcat-5-v1 需先构建）
bash pipelines/tomcat-5/scripts/build-image.sh initial v1
bash pipelines/tomcat-5/scripts/deploy.sh
bash pipelines/tomcat-5/scripts/verify.sh
```

## 发布新版本

- Jenkins Web：<http://10.20.50.151:30099/job/tomcat-5-canary/> → 「立即构建」
  - `APP_VERSION`：如 `v2`
  - `ACTION`：`deploy`（构建+金丝雀）/ `rollback`（abort 回滚）/ `status`（仅查看）
  - `TRAFFIC`：默认 `true`，Jenkins 后台持续请求入口，保证 Prometheus 有 5xx/P95 样本
- 命令行：`auto-canary tomcat-5 jenkins v2 deploy`

## 判定口径

`AnalysisTemplate/tomcat-5-canary-auto` 使用 `istio-system` 的 Prometheus：
- `canary-5xx-rate`：5xx 率 > 0.05 判失败
- `canary-p95-latency`：P95 > 2000ms 判失败
- 两档各 `count=3, interval=10s, failureLimit=0`；任一指标失败即 abort 回滚。

## 回滚演练

1. 将 `manifests/07-rollout.yaml` 的 analysis step 阈值临时调严（如 `error-threshold: "0.0001"`），提交推送到 Gitea `main`。
2. 触发 Jenkins `ACTION=deploy, APP_VERSION=vN`，保持 `TRAFFIC=true`。
3. 观察 `auto-canary tomcat-5 runs` 出现 `Failed`，Rollout phase=`Degraded`，VirtualService 权重回到 `tomcat-5-stable => 100 / tomcat-5-canary => 0`。
4. 恢复阈值并重新触发 Jenkins 发布。

## 与其余流水线的差异

- `tomcat-1`：直接改 ConfigMap `APP_VERSION`，无镜像构建，脚本触发。
- `tomcat-2`：Argo CD GitOps，kustomize overlays 多环境。
- `tomcat-3`：蓝绿发布，人工 promote。
- `tomcat-4`：Flux + Flagger GitOps，MetricTemplate 判定。
- **`tomcat-5`**：Jenkins 编排 CI（不可变镜像构建推送）+ CD（patch Rollout、等待判定、失败 abort），适合与 Jenkins 生态集成的场景。
