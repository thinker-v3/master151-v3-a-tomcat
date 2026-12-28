# tomcat-2 · 自动金丝雀流水线（GitOps 模式 · 多环境 dev/test/prod）

master151-v3-a 集群中的第二条 Argo Rollouts 自动金丝雀流水线（基线资源名 `tomcat-2`）。
与 `tomcat-1` 的**脚本/kubectl 模式**不同，`tomcat-2` 由 **Argo CD** 从 Git 持续同步（selfHeal + prune），
并按主流 Kustomize 标准拆分为 **`base/`（环境无关）+ `overlays/{dev,test,prod}`（环境差异）**。

## 环境矩阵

| 环境 | 命名空间 | 入口（NodePort） | 副本 | 当前版本 | Argo CD Application | Kustomize 路径 |
|---|---|---|---|---|---|---|
| **prod** | `tomcat-2-prod` | <http://10.20.50.151:30089/> | 3 | `v5`（Build `0e6e0f69`） | `tomcat-2-prod` | `pipelines/tomcat-2/overlays/prod` |
| **test** | `tomcat-2-test` | <http://10.20.50.151:30092/> | 2 | `v2` | `tomcat-2-test` | `pipelines/tomcat-2/overlays/test` |
| **dev** | `tomcat-2-dev` | <http://10.20.50.151:30091/> | 1 | `v2` | `tomcat-2-dev` | `pipelines/tomcat-2/overlays/dev` |

> 命名规范：命名空间与 Argo CD Application 均为 `<app>-<env>`，镜像 tag 为不可变 `<app>-<git-short-sha>`；详见 [docs/NAMING.md](docs/NAMING.md)。
> 环境差异由各 `overlays/<env>` 声明（Namespace、副本数、`APP_VERSION`、`APP_ENV`、镜像）；三环境共用 `base/` 的资源名、Rollout 策略、AnalysisTemplate 与金丝雀步骤。

## 目录

```text
tomcat-2/
├── README.md               本速查卡
├── pipeline.env            流水线参数与环境矩阵（NS / NodePort / 副本 / 版本）
├── base/                   kustomize base：环境无关清单（ConfigMap/Service/Gateway/VS/Rollout/AnalysisTemplate，不写死 namespace）
├── overlays/
│   ├── prod/                    00-namespace.yaml（tomcat-2-prod）+ kustomization.yaml（3 副本，不可变 SHA 镜像）
│   ├── test/                    00-namespace.yaml（tomcat-2-test）+ kustomization.yaml（2 副本）
│   └── dev/                     00-namespace.yaml（tomcat-2-dev）+ kustomization.yaml（1 副本）
├── app/                    本流水线自己的应用（Dockerfile + index.jsp，展示 Version 与 Build SHA）
├── scripts/
│   ├── env.sh              环境解析（ENV=dev|test|prod → NS / NODE_PORT / URL / APP_ARGO）
│   ├── build-image.sh      不可变镜像构建推送（tag=<app>-<git-short-sha>）
│   ├── build-oci.py        无 Docker daemon 下的 OCI 增量层构建（写入溯源 Label）
│   ├── bootstrap.sh        一次性：按环境固定网关 NodePort（30089/30092/30091）并验证
│   ├── verify.sh           环境端到端验证（ENV=dev|test|prod）
│   └── auto-canary.sh      操作台（ENV=dev|test|prod，setver 在 GitOps 下拒绝执行）
├── docs/
│   ├── NAMING.md           统一命名规范（环境/镜像/资源名）
│   └── AUTO_CANARY.md      方案与回滚演练说明
└── logs/                   操作日志
```

渲染检查（在 151 或任意有 kubectl 的机器）：`kubectl kustomize pipelines/tomcat-2/overlays/dev`。

## 首次引导（已完成后无需重复）

1. 推送 main 到 Gitea，确认 Argo CD 仓库凭据 `argocd/repo-gitea` 存在。
2. `GITEA_TOKEN=*** bash argocd/scripts/setup-tomcat-2.sh`：应用 3 个 Application 并按环境跑 `bootstrap.sh` 固定 NodePort。

## 日常发布（GitOps：改 Git 即发布）

1. 只改目标环境：`overlays/<env>/kustomization.yaml` 的 `APP_VERSION` patch（同时更新 `pipeline.env` 的 `<ENV>_VERSION`）。
2. `git commit` + 推送（先 `pull --rebase`）到 Gitea、Gitee、GitHub。
3. Argo CD 约 3 分钟内自动 Sync 对应 Application → Rollout 自动金丝雀 `10% → analysis → 50% → analysis → 100%`。

```bash
ENV=dev  auto-canary tomcat-2 status     # 或 auto-canary tomcat-2 dev status
ENV=test auto-canary tomcat-2 watch 60
ENV=prod auto-canary tomcat-2 runs
ENV=prod auto-canary tomcat-2 traffic 100
```

## 标准镜像发布（改应用代码 → 不可变 commit-SHA 镜像 → 换 tag）

prod 已统一为不可变 tag：`10.20.50.151:30085/giteaadmin/tomcat-images:tomcat-2-0e6e0f69`（`APP_VERSION=v5`；上一版为 `tomcat-2-c59bcd8b` / `v4`）。

1. 改 `pipelines/tomcat-2/app/index.jsp`（`Dockerfile` 把它 COPY 到 `/usr/local/tomcat/webapps/ROOT/index.jsp`），先 pull 后 commit/push 到 Gitea，记下新 HEAD 短 SHA。
2. 在 151 上构建并推送镜像（151 无 Docker daemon，用 `ctr` 基于基础镜像增量构建 OCI 层，等价于该 Dockerfile；tag 自动取 Gitea main HEAD 前 8 位，已存在则拒绝覆盖）：

```bash
export GITEA_TOKEN=$(kubectl -n argocd get secret repo-gitea -o jsonpath='{.data.password}' | base64 -d)
bash pipelines/tomcat-2/scripts/build-image.sh
# → 10.20.50.151:30085/giteaadmin/tomcat-images:tomcat-2-<git-short-sha>
```

3. 改 `overlays/prod/kustomization.yaml`：patch `/spec/template/spec/containers/0/image` 为新 SHA tag、env `BUILD_SHA` 为同一 SHA、`APP_VERSION` 递增；同步更新 `pipeline.env`，先 pull 后 push 到 Gitea。Argo CD 自动同步 → 同一套自动金丝雀。配置规范见 [docs/NAMING.md](docs/NAMING.md)。

> 镜像仓库：Gitea 28.5 内置容器注册表 `10.20.50.151:30085`，镜像仓库 `giteaadmin/tomcat-images` 为集群内网公开（匿名可拉，无需 imagePullSecret）；推送用 `argocd/repo-gitea` 的 token。4 个节点 containerd 需配置 HTTP 拉取：`/etc/containerd/certs.d/10.20.50.151:30085/hosts.toml`（`server = "https://10.20.50.151:30085"` + `[host."http://10.20.50.151:30085"]`）以及在 `/etc/containerd/config.toml` 增加 `[plugins."io.containerd.cri.v1.images".registry.configs."10.20.50.151:30085"] plain_http = true`，改后重启 containerd。

## 回滚

- GitOps 回滚 = `git revert` 坏提交并 push，Argo CD 同步回旧 overlay；或在 Argo CD 页面 `tomcat-2-<env>` 执行 Rollback。
- 不要直接 `kubectl patch/apply`：`selfHeal: true` 会把集群状态拉回 Git 声明；`auto-canary.sh setver` 已禁用。

详细原理与演练见 [docs/AUTO_CANARY.md](docs/AUTO_CANARY.md)；Argo CD 侧见 [argocd/README.md](../../argocd/README.md)。
