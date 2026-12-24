# Argo Rollouts 控制器安装（master151-v3-a）

- 集群：`thinker-v3`（K8s v1.38.0，151–154，Istio 1.32.2 ambient）
- 版本：Argo Rollouts **v1.8.3**（`quay.io/argoproj/argo-rollouts:v1.8.3`）
- 命名空间：`argo-rollouts`
- 官方清单：`manifests/rollouts-1.8.3.yaml`（原样留存）
- kubectl 插件：`/usr/local/bin/kubectl-argo-rollouts`（v1.8.3+49fa151）
- CRD：`rollouts` / `analysisruns` / `analysistemplates` / `clusteranalysistemplates` / `experiments.argoproj.io`
- 指标 Service：`argo-rollouts-metrics:8090`（ClusterIP，未暴露 NodePort）

## 安装步骤（在 151 上执行）

```bash
# 镜像预拉（4 节点走代理 http://10.20.50.4:10809）
bash argo-rollouts/scripts/prep.sh
# 安装控制器与 kubectl 插件
bash argo-rollouts/scripts/deploy.sh
# 验证
bash argo-rollouts/scripts/verify.sh
```

控制器镜像为 distroless，容器内无 shell/curl；控制器指标从 master 节点 `curl http://<ClusterIP>:8090/metrics` 获取。
