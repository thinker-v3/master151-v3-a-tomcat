# master151-v3-a-tomcat-1

用于 master151-v3-a Kubernetes 集群的 CI/CD、GitOps、自动金丝雀发布与回滚实验。

## 当前部署（Argo Rollouts 自动金丝雀）

- 命名空间：`tomcat-1`（Istio ambient）
- Rollout：`tomcat-1`（3 副本，替代原 Deployment；原清单归档于 `baseline/`）
- 镜像：Tomcat 10.1 / JDK 21 Temurin
- 入口：Gateway API `tomcat-1-gateway` + 原生 `tomcat-1-gateway-legacy` → NodePort `30088`
- 访问：<http://10.20.50.151:30088/>
- 权重路由：`VirtualService/tomcat-1-canary`（`primary` 路由，由 Argo Rollouts 改写）
- 自动判定：`AnalysisTemplate/tomcat-1-canary-auto`（Prometheus 5xx 率 > 5% 或 P95 > 2000ms 即失败回滚）
- 页面显示版本、Pod 与节点，便于观察 stable/canary 分流

## 目录

```text
manifests/       命名空间、ConfigMap、Service、Gateway/VirtualService、Rollout、AnalysisTemplate
argo-rollouts/   Argo Rollouts 标准交付目录（安装/验证/切换/自动金丝雀操作台、文档、日志）
baseline/        切换前的原始 Deployment 清单（仅作基线留存，勿 apply）
scripts/         一键部署脚本
app/             可供后续 CI/CD 构建自定义镜像的示例应用
docs/            实验说明
logs/            部署日志
```

## 部署与发布

```bash
# 首次安装 Argo Rollouts 控制器并切换 tomcat-1（在 151 上）
bash argo-rollouts/scripts/deploy.sh
bash argo-rollouts/scripts/deploy-canary.sh

# 触发一次自动金丝雀：把 07-rollout.yaml 的 APP_VERSION 改成 v2 后 apply/push
kubectl apply -f manifests/07-rollout.yaml
auto-canary watch 60
```

详细方案见 [argo-rollouts/README.md](argo-rollouts/README.md) 与 [argo-rollouts/docs/AUTO_CANARY.md](argo-rollouts/docs/AUTO_CANARY.md)，基础 CI/CD 实验见 [docs/CICD.md](docs/CICD.md)。
