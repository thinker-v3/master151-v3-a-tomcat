# tomcat-2 命名规范（GitOps + 不可变镜像）

为方便对照学习，本流水线所有对象按统一规则命名：**环境用 `<app>-<env>`，镜像用 `<app>-<git-short-sha>`，人类可读版本单独放 `APP_VERSION`**。

## 1. 环境标识：`<app>-<env>`

| 环境 | 命名空间 / Argo CD Application | 入口 NodePort | 副本 | APP_ENV | APP_VERSION |
|---|---|---|---|---|---|
| prod | `tomcat-2-prod` | `30089` | 3 | `prod` | `v5` |
| test | `tomcat-2-test` | `30092` | 2 | `test` | `v2` |
| dev | `tomcat-2-dev` | `30091` | 1 | `dev` | `v2` |

- 命名空间由各 `overlays/<env>/00-namespace.yaml` 声明（**base 不写死 namespace**，由 overlay 统一注入），带 `istio.io/dataplane-mode: ambient` 标签与 `sync-wave: -1`。
- Argo CD Application 与命名空间**同名**（`argocd/applications/tomcat-2-prod.yaml` 等），`destination.namespace` 一致，便于一眼对应。
- 统一操作台：`ENV=dev|test|prod auto-canary tomcat-2 status|watch|runs|traffic`；`scripts/env.sh` 用 `APP_ARGO="$NS"` 推导，无 prod 特例。

## 2. 镜像标识：不可变 `<app>-<git-short-sha>`

```text
10.20.50.151:30085/giteaadmin/tomcat-images:tomcat-2-0e6e0f69
└────────────── registry ──────────────┘ └── tag ──┘
                                            <app>-<Gitea main HEAD 前 8 位>
```

- **每次 Git 提交 SHA 不同 → 镜像 tag 每次都变**，且 `build-image.sh` 在推送前检查 tag 已存在则拒绝覆盖，保证 tag 不可变（immutable）。
- 人类可读版本仍由 Rollout 环境变量 `APP_VERSION=vN` 承载，页面同时展示 `Version: v5` 与 `Build: 0e6e0f69`，二者一一对应。
- OCI 镜像 config 写入溯源标签：`org.opencontainers.image.revision=<sha>`、`org.opencontainers.image.version=<vN>`。
- **自指问题的处理**：镜像 tag 取「源码提交」的 SHA，随后的部署清单提交引用该 tag（`image` 与 `BUILD_SHA` 同步更新）。因此镜像内容、tag、页面 Build 三者严格对应源码版本，而部署清单提交只是引用者。

```bash
# 在 151 上，token 从集群 Secret 临时读取，不落盘
export GITEA_TOKEN=$(kubectl -n argocd get secret repo-gitea -o jsonpath='{.data.password}' | base64 -d)
bash pipelines/tomcat-2/scripts/build-image.sh          # 自动取 Gitea main HEAD 前 8 位作为 tag
# 也可显式指定：build-image.sh <commit_sha> [app_version]
```

## 3. 命名空间内资源名（三环境保持一致）

| 类别 | 名称 | 作用 |
|---|---|---|
| Rollout | `tomcat-2` | Argo Rollouts 金丝雀控制器，管理 ReplicaSet 与发布步骤 |
| Service | `tomcat-2` | 主 Service（ClusterIP，selector `app=tomcat-2`） |
| Service | `tomcat-2-stable` / `tomcat-2-canary` | 稳定/金丝雀分桶，控制器自动追加 `rollouts-pod-template-hash` |
| Gateway | `tomcat-2-gateway` / `tomcat-2-gateway-legacy` | Gateway API 入口（拉起网关 Pod）+ Istio 原生 Gateway（供 VS 绑定） |
| Service | `tomcat-2-gateway-istio` | Istio 控制器生成的网关 NodePort Service，按环境固定端口 |
| VirtualService | `tomcat-2-canary` | 承载 stable/canary 权重（Argo Rollouts 改写，Argo CD `ignoreDifferences`） |
| ConfigMap | `tomcat-2-root` | dev/test 用（prod 已移除挂载，页面来自自定义镜像内 `index.jsp`） |
| AnalysisTemplate | `tomcat-2-canary-auto` | Prometheus 5xx 率 / P95 自动判定模板 |

- 资源名**不带环境后缀**：三个环境命名空间天然隔离，名称一致才能用同一套 `base/` 与操作脚本对照学习。
- 公共标签：`app=tomcat-2`、`app.kubernetes.io/part-of=master151-v3-a-tomcat`、`app.kubernetes.io/instance=<namespace>`、`env=<env>`。

## 4. 为什么这样命名

1. **环境身份显式**：`tomcat-2` 无法从名字看出是生产还是开发；`tomcat-2-prod` 与 `tomcat-2-dev/test` 对齐，降低误操作风险。
2. **镜像不可变、可追溯**：`v3`、`latest` 这类可变 tag 可被覆盖，回滚时「同名不同内容」；commit SHA tag 唯一对应一次源码提交，可精确回滚到任意历史构建。
3. **可读性与机器可读性分离**：人看 `APP_VERSION=v4`，机器/流水线看 `<sha>` 与 OCI Label，各司其职。
