# CI/CD 实验路线

当前仓库以**多金丝雀流水线**组织：每条流水线位于 `pipelines/<name>/`。当前仅 `tomcat-1` 在集群中由 Argo Rollouts 纳管为自动金丝雀（方案见 [../pipelines/tomcat-1/docs/AUTO_CANARY.md](../pipelines/tomcat-1/docs/AUTO_CANARY.md)）；`tomcat-2`、`tomcat-3` 仅在仓库保留空目录占位（仅 `.gitkeep`）、未部署（集群命名空间与 30089/30090 端口已删除），需要时用 `scripts/new-pipeline.sh` 从模板生成后再部署。规范见 [PIPELINE-STANDARD.md](PIPELINE-STANDARD.md)。

## 1. 验证应用（以 tomcat-1 为例）

```bash
curl http://10.20.50.151:30088/
kubectl -n tomcat-1 get rollout,svc,virtualservice -o wide
auto-canary tomcat-1 status
auto-canary tomcat-1 traffic 100
```

连续访问页面，可以观察 stable/canary 两个 ReplicaSet 的版本分布。其余流水线（tomcat-2→30089、tomcat-3→30090）目前为空目录占位未部署，启用后同理操作。

## 2. GitOps 同步实验

在 Argo CD 中为每条流水线创建 Application（注意不要 selfHeal `VirtualService` 的权重）：

- Repository：本仓库的 Gitee 或 GitHub 地址
- Revision：`main`
- Path：`pipelines/<name>/manifests`（如 `pipelines/tomcat-1/manifests`）
- Destination server：`https://kubernetes.default.svc`
- Destination namespace：`<name>`
- `ignoreDifferences`：忽略 `networking.istio.io/VirtualService` 的 `.spec.http[].route[].weight`

修改 `pipelines/<name>/manifests/07-rollout.yaml` 的 `APP_VERSION` 并推送后同步，Rollout 自动进入 10% → 分析 → 50% → 分析 → 100%。

## 3. CI 构建实验

公共示例应用 `app/`（`Dockerfile` + `index.jsp`）提供自定义镜像基础：

```bash
docker build -t your-registry/tomcat-1:$(git rev-parse --short HEAD) app
docker push your-registry/tomcat-1:$(git rev-parse --short HEAD)
```

把对应流水线 `manifests/07-rollout.yaml` 中的镜像改为构建产物，即可验证 CI/CD 的镜像交付链路与自动金丝雀。

## 4. 自动金丝雀与回滚

```bash
auto-canary <name> setver v2        # 修改 APP_VERSION 触发自动发布
auto-canary <name> watch 60         # 观察自动推进
auto-canary <name> runs             # 查看 AnalysisRun 的 5xx / P95 采样
auto-canary <name> traffic 100      # 统计入口版本分布
```

分析失败时 Rollout 自动 `Degraded` 并把权重回退到 stable 100%；恢复阈值与版本后重新 apply 即可回到 `Healthy`。
