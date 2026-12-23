# master151-v3-a-tomcat-1

用于 master151-v3-a Kubernetes 集群的 CI/CD、GitOps、发布与回滚实验。

## 当前部署

- 命名空间：`tomcat-1`
- Deployment：`tomcat-1`，3 副本
- 镜像：Tomcat 10.1 / JDK 21 Temurin
- 服务：NodePort `30088`
- 访问：<http://10.20.50.151:30088/>
- 页面显示 Pod、节点与版本，便于观察滚动发布。

## 目录

```text
manifests/   Kubernetes 命名空间、ConfigMap、Deployment、Service
scripts/     部署脚本
app/         可供后续 CI/CD 构建自定义镜像的示例应用
docs/        实验说明
logs/        部署日志
```

## 部署

```bash
cd /Users/hu/git/thinker-v3/master151-v3-a-tomcat-1
bash scripts/deploy.sh
```

## 后续实验

1. 修改 `manifests/01-configmap.yaml` 中的页面或 `APP_VERSION`，提交并推送。
2. 在 Argo CD 中创建本仓库的 Application，观察同步与发布过程。
3. 将 `app/` 构建为镜像并推送镜像仓库后，把 Deployment 的镜像改成自定义镜像。
4. 结合 Flagger 做金丝雀发布，或接入 Gitea Actions / Jenkins 做完整 CI/CD。

详细步骤见 [docs/CICD.md](docs/CICD.md)。
