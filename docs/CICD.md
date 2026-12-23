# CI/CD 实验路线

## 1. 验证应用

```bash
curl http://10.20.50.151:30088/
kubectl -n tomcat-1 get pods -o wide
kubectl -n tomcat-1 rollout history deployment/tomcat-1
```

连续访问页面，可以观察请求由不同 Pod 响应。

## 2. GitOps 同步实验

在 Argo CD 中创建 Application：

- Repository：本仓库的 Gitee 或 GitHub 地址
- Revision：`main`
- Path：`manifests`
- Destination server：`https://kubernetes.default.svc`
- Destination namespace：`tomcat-1`
- Sync Policy：Manual 或 Automated

修改版本号并推送后，在 Argo CD 中执行 Sync，观察 Deployment 滚动更新。

## 3. CI 构建实验

`app/Dockerfile` 提供了自定义镜像基础示例：

```bash
docker build -t your-registry/tomcat-1:$(git rev-parse --short HEAD) app
docker push your-registry/tomcat-1:$(git rev-parse --short HEAD)
```

把 `manifests/02-deployment.yaml` 中的镜像改为构建产物，即可验证 CI/CD 的镜像交付链路。

## 4. 发布与回滚

```bash
kubectl -n tomcat-1 set image deployment/tomcat-1 tomcat=<new-image>
kubectl -n tomcat-1 rollout status deployment/tomcat-1
kubectl -n tomcat-1 rollout undo deployment/tomcat-1
```

后续可接入 Flagger，将 Deployment 替换为 Canary 资源，实现基于指标的金丝雀发布。
