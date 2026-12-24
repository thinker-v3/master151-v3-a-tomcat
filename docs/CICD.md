# CI/CD 实验路线

当前 tomcat-1 已由 Argo Rollouts 纳管为**自动金丝雀**发布，完整方案见 [../argo-rollouts/docs/AUTO_CANARY.md](../argo-rollouts/docs/AUTO_CANARY.md)。

## 1. 验证应用

```bash
curl http://10.20.50.151:30088/
kubectl -n tomcat-1 get rollout,svc,virtualservice -o wide
auto-canary status
auto-canary traffic 100
```

连续访问页面，可以观察 stable/canary 两个 ReplicaSet 的版本分布。

## 2. GitOps 同步实验

在 Argo CD 中创建 Application（注意不要 selfHeal `VirtualService` 的权重）：

- Repository：本仓库的 Gitee 或 GitHub 地址
- Revision：`main`
- Path：`manifests`
- Destination server：`https://kubernetes.default.svc`
- Destination namespace：`tomcat-1`
- `ignoreDifferences`：忽略 `networking.istio.io/VirtualService` 的 `.spec.http[].route[].weight`

修改 `manifests/07-rollout.yaml` 的版本号并推送后同步，Rollout 自动进入 10% → 分析 → 50% → 分析 → 100%。

## 3. CI 构建实验

`app/Dockerfile` 提供了自定义镜像基础示例：

```bash
docker build -t your-registry/tomcat-1:$(git rev-parse --short HEAD) app
docker push your-registry/tomcat-1:$(git rev-parse --short HEAD)
```

把 `manifests/07-rollout.yaml` 中的镜像改为构建产物，即可验证 CI/CD 的镜像交付链路与自动金丝雀。

## 4. 自动金丝雀与回滚

```bash
auto-canary setver v2        # 修改 APP_VERSION 触发自动发布
auto-canary watch 60         # 观察自动推进
auto-canary runs             # 查看 AnalysisRun 的 5xx / P95 采样
```

分析失败时 Rollout 自动 `Degraded` 并把权重回退到 stable 100%；恢复阈值与版本后重新 apply 即可回到 `Healthy`。
