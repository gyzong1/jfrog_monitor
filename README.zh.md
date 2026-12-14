# JF Monitor

> 语言 / Language: [English](README.md) | **中文（简体）**

面向 **JFrog Artifactory**（及可选 Xray）的性能与安全监控平台。采集、存储与 Dashboard 集成于单一服务，无需另行部署 Prometheus / Grafana。

| | |
| --- | --- |
| **交付形态** | 发布包 `jf-monitor-<VERSION>-release.tar.gz`（Server 镜像、Agent、Helm Chart、脚本） |
| **架构** | linux/amd64 · linux/arm64 |
| **部署** | Docker Compose 或 Kubernetes（Helm） |
| **可选组件** | 各 Artifactory 节点上的 Node Agent（主机 / 请求 / TCP 等） |
| **内部文档** | 仓库内 [`internal/`](internal/README.md)（开发指南、指标说明、待办；**不随安装包分发**） |
| **产品介绍页** | 源码仓库 [`docs/index.html`](docs/index.html)（**不随安装包分发**；可在浏览器中打开；文档为预生成 HTML，改 Markdown 后运行 `python3 docs/build-pages.py`） |

---

## 目录

- [架构](#架构)
- [能力概览](#能力概览)
- [前置条件](#前置条件)
- [快速开始（Docker Compose）](#快速开始docker-compose)
- [Kubernetes（Helm）](#kuberneteshelm)
- [登录与账号](#登录与账号)
- [配置 Artifactory](#配置-artifactory)
- [Node Agent（可选）](#node-agent可选)
- [升级](#升级)
- [常用配置](#常用配置)
- [目录结构](#目录结构)

---

## 架构

### 部署拓扑

```mermaid
%%{init: {"theme": "dark", "flowchart": {"curve": "basis", "padding": 14}}}%%
flowchart LR
  subgraph Users["运维 / 研发"]
    Browser["浏览器"]
  end

  subgraph Server["JF Monitor Server"]
    UI["Web UI :18080"]
    API["FastAPI /api"]
    TSDB[("SQLite<br/>metrics · auth")]
    UI --- API
    API --- TSDB
  end

  subgraph Cluster["Artifactory 集群"]
    AF1["节点 A"]
    AF2["节点 B"]
    AG1["jf-agent :9105"]
    AG2["jf-agent :9105"]
    AF1 -.-> AG1
    AF2 -.-> AG2
  end

  Browser -->|"HTTPS / HTTP"| UI
  API -->|"metrics · REST · Xray"| AF1
  API -->|"metrics · REST · Xray"| AF2
  API -.->|"可选拉取 /metrics"| AG1
  API -.->|"可选拉取 /metrics"| AG2
```

### 数据流

```mermaid
%%{init: {"theme": "dark", "flowchart": {"curve": "basis", "padding": 14}}}%%
flowchart TB
  subgraph Sources["数据源"]
    AF["Artifactory<br/>Ping · /metrics · REST"]
    XR["Xray<br/>Violations · 漏洞"]
    AG["Node Agent :9105<br/>CPU · 磁盘 · 请求 · TCP"]
    PROM["任意 Prometheus<br/>/metrics"]
  end

  subgraph Core["JF Monitor（单进程）"]
    SCH["Scheduler<br/>按间隔采集"]
    COL["Collectors"]
    DB[("TSDB / SQLite")]
    WEB["React Dashboard<br/>YAML 面板"]
    SCH --> COL --> DB --> WEB
  end

  AF --> COL
  XR --> COL
  AG --> COL
  PROM --> COL
```

### 组件说明

| 组件 | 作用 | 部署位置 |
| --- | --- | --- |
| **Server** | 采集调度、SQLite 存储、REST API、Web UI | Docker / Kubernetes |
| **Node Agent**（可选） | 主机资源、请求日志、TCP 等节点侧指标；**被动拉取**，不主动推送 | 各 Artifactory 主机 |
| **配置** | 集群、节点、采集间隔、面板 YAML | `config/`（PVC / 宿主机挂载） |
| **数据** | 时序样本、登录账号、恢复码 | `data/`（PVC / 宿主机挂载） |

容器以非 root **UID/GID `10001`** 运行；Server 需能访问 Artifactory（及启用 Agent 时的 `:9105`）。

---

## 能力概览

- **性能**：QPS、流量、线程 / DB / 连接池、磁盘与 Filestore、存储总览与增长报告等
- **健康**：节点 Ping、版本、可用性时间线；按集群 / 节点筛选；Artifactory 健康与调优报告（HTML / PDF / JSON + AI 简报）
- **安全（Xray，可关）**：违规总览、Watch / 项目分布、漏洞级别与类型、EOL / 恶意包、Issue 查询、周期报告导出
- **平台面**：Access / Projects / Federation（RTFS）专用页；指标查询
- **可扩展**：YAML Dashboard；可额外配置任意 Prometheus `/metrics` 目标
- **运维**：多用户登录、在线/离线升级、Helm 安装；可选 Support Bundle 离线分析（`features.support_bundle`，默认关）

---

## 前置条件

| 场景 | 要求 |
| --- | --- |
| Docker Compose | Docker 20.10+、Compose v2+ |
| Kubernetes | K8s 1.23+、Helm 3.8+、可用镜像与 RWO 存储 |
| Agent | Linux amd64/arm64；可读 Artifactory 日志目录 |
| 网络 | Server → Artifactory；若启用 Agent，Server → 节点 `:9105` |

发布包示例：`jf-monitor-<VERSION>-release.tar.gz`。版本以包内 `VERSION` 为准：`cat VERSION`。

---

## 快速开始（Docker Compose）

适合大多数内网首次部署。以下命令均在**解压后的安装包根目录**执行。

```bash
# 1. 解压
tar xzf jf-monitor-<VERSION>-release.tar.gz
mv jf-monitor-<VERSION>-release jf-monitor
cd jf-monitor

# 2. 目录权限（容器 UID 10001）
sudo chown -R 10001:10001 ./

# 3. 启动（离线：使用包内 images/）
./start.sh

# 4. 访问
# 浏览器打开 http://<server-ip>:18080
```

| 操作 | 命令 / 地址 |
| --- | --- |
| Web UI | `http://<server-ip>:18080` |
| 默认账号 | `admin` / `password`（**首次登录须立即改密**） |
| 停止 | `./stop.sh` |
| 版本 | `./version.sh` |

---

## Kubernetes（Helm）

使用包内 `helm/jf-monitor/`。Chart **不含** Agent（仍装在 Artifactory 主机）。单节点（SQLite）；默认 Service 为 **ClusterIP**。完整参数见 `helm/jf-monitor/values.yaml` 与 [helm/jf-monitor/README.zh.md](helm/jf-monitor/README.zh.md)（[English](helm/jf-monitor/README.md)）。

### 从私有 Registry 安装

```bash
kubectl create namespace jf-monitor

kubectl -n jf-monitor create secret docker-registry jf-monitor-regcred \
  --docker-server=<registry-host> \
  --docker-username='<user>' \
  --docker-password='<token>' \
  --docker-email='unused@example.com'

helm upgrade --install jf-monitor ./helm/jf-monitor \
  --namespace jf-monitor --create-namespace \
  --set image.repository=<registry>/jf-monitor \
  --set image.tag=<VERSION> \
  --set imagePullSecrets[0].name=jf-monitor-regcred
```

> `--docker-server` 只填主机名（不要带仓库路径）；Secret 与 Release 须同命名空间。

### 离线安装

须将镜像导入 **Kubernetes 节点**（本机 `docker load` ≠ 节点已有镜像）：

```bash
gunzip -c images/jf-monitor-<VERSION>-linux-amd64.tar.gz | docker load   # 或 arm64
# 再按环境导入节点，例如：kind load / k3d image import …

helm upgrade --install jf-monitor ./helm/jf-monitor \
  -n jf-monitor --create-namespace \
  --set image.repository=jf-monitor \
  --set image.tag=<VERSION> \
  --set image.pullPolicy=Never
```

### 访问 UI

| 方式 | 用法 |
| --- | --- |
| ClusterIP（默认） | `kubectl -n jf-monitor port-forward svc/jf-monitor 18080:18080` → `http://127.0.0.1:18080` |
| NodePort | `--set service.type=NodePort --set service.nodePort=31808` |
| LoadBalancer / Ingress | `--set service.type=LoadBalancer` / `--set ingress.enabled=true` |

### 持久化与常用参数

| PVC | 路径 | 默认容量 |
| --- | --- | --- |
| config | `/app/config` | `1Gi` |
| data | `/app/data` | `50Gi` |

| 键 | 说明 |
| --- | --- |
| `image.repository` / `tag` | 镜像 |
| `image.pullPolicy` | 离线常用 `Never` |
| `persistence.data.size` | 数据盘 |
| `demoMode` | 演示数据 |

```yaml
# my-values.yaml
image:
  repository: <registry>/jf-monitor
  tag: "<VERSION>"
imagePullSecrets:
  - name: jf-monitor-regcred
persistence:
  data:
    size: 50Gi
```

```bash
helm upgrade --install jf-monitor ./helm/jf-monitor \
  -n jf-monitor --create-namespace -f my-values.yaml
```

升级用 `helm upgrade` 换镜像（**不要**在节点上跑 `update-server.sh`）。卸载：

```bash
helm uninstall jf-monitor -n jf-monitor
# PVC 默认保留；确认无用后再删：
kubectl -n jf-monitor delete pvc -l app.kubernetes.io/instance=jf-monitor
```

首次启动会向空 PVC 写入默认配置；之后 upgrade **不覆盖** PVC。PVC 需对 UID `10001` 可写。

---

## 登录与账号

Web UI 与 `/api/*`（健康检查、登录/恢复除外）均需登录。会话为 HttpOnly Cookie，默认空闲超时 **8 小时**（设置中可改）。

| 项 | 说明 |
| --- | --- |
| 默认用户 | `admin`（内置，不可删除） |
| 默认密码 | `password` → 首次登录必须修改 |
| 密码规则 | ≥8 位，含大小写、数字、特殊字符；不可与用户名或默认密码相同 |
| 恢复码 | 启动写入 `data/admin-recovery.txt`（建议 `chmod 600`，勿入库） |
| 多用户 | 设置 → 安全 → 用户；角色：管理员 / 用户；上限 50 |

连续失败 5 次锁定约 60 秒。忘记密码：

1. 登录页「使用恢复码」重置内置 admin（之后须再改密）
2. Docker Compose：`./reset-admin-password.sh`
3. Kubernetes：

```bash
kubectl -n jf-monitor exec -it deploy/jf-monitor -- \
  python -m app.tools.reset_admin_password --data-dir /app/data
```

---

## 配置 Artifactory

1. 打开 Web UI → **设置 → Artifactory 集群**
2. 添加集群与节点：URL、Token；若已部署 Agent，填写 `http://<node-ip>:9105`
3. 顶栏选择集群 / 节点范围后保存；下一轮采集生效，无需重启

也可编辑宿主机 `config/config.yaml`（挂载持久化）。

### 界面语言

在 **设置 → 外观** 中选择 **中文** 或 **English**。选项写入 `config.yaml` 的 `ui.language`（`zh` | `en`，默认 `zh`），并作用于 Web 界面、Dashboard、API 目录文案、采集进度与 HTML/PDF 报告。

```yaml
ui:
  theme: light
  language: zh   # 或 en
```

---

## Node Agent（可选）

在需要主机侧指标的 Artifactory 节点上安装，使用包内 `agent/`。

### Artifactory 前置

在 `$ARTIFACTORY_HOME/var/etc/system.yaml` 开启 metrics 后**重启 Artifactory**：

```yaml
artifactory:
    metrics:
        enabled: true
access:
    metrics:
        enabled: true
event:
    metrics:
        enabled: true
integration:
    metrics:
        enabled: true
observability:
    metrics:
        enabled: true
```

（可选）S3 / 连接池日志：在 `logback.xml` 的 `</configuration>` 前增加 `connectionpool` appender（详见发布包内完整示例或运维文档）；此项无需重启。

### 安装与启动

```bash
cd agent
cp agent.yaml.example agent.yaml
# 按本机路径修改日志文件路径
./start.sh

./stop.sh
curl -s http://127.0.0.1:9105/health
```

| 二进制 | 架构 |
| --- | --- |
| `bin/jf-agent-linux-amd64` | x86_64 |
| `bin/jf-agent-linux-arm64` | aarch64 |

在 Server 对应节点配置：`agent_url: http://<node-ip>:9105`。

---

## 升级

保留 `config/`、`data/` 与各节点 `agent.yaml`；只更新 Server 镜像与 Agent 二进制。

### Docker Compose

**在线更新**

1. Web UI 侧栏 **在线更新** → 填写通道 URL / Token → 检查并下载  
2. 宿主机安装目录执行：

```bash
cd /opt/jf-monitor
./update-server.sh --from-online
```

环境变量优先：`JF_MONITOR_UPDATE_URL`、`JF_MONITOR_UPDATE_TOKEN`。

**离线包 / Registry**

```bash
# 离线包
tar xzf jf-monitor-<VERSION>-release.tar.gz -C /tmp
cd /opt/jf-monitor
./update-server.sh --from /tmp/jf-monitor-<VERSION>-release

# Registry
export JF_MONITOR_IMAGE=<registry>/jf-monitor:<VERSION>
./update-server.sh
```

升级后如遇权限问题：`sudo chown -R 10001:10001 ./`

**Agent**

```bash
cd /opt/jf-monitor/agent
./update.sh --from /tmp/jf-monitor-<VERSION>-release/agent
```

Server 与 Agent 可分别升级；大版本建议同步。

### Kubernetes

使用 `helm upgrade`（见上文），勿使用宿主机 `update-server.sh`。

---

## 常用配置

| 项 | 方式 | 默认 |
| --- | --- | --- |
| Web 端口 | `.env` → `JF_MONITOR_PORT` 或改 `docker-compose.yml` | `18080` |
| 空闲超时 | 设置 → 安全 | 8 小时 |
| 集群 / 节点 | 设置页或 `config/config.yaml` | 启动后配置 |
| 采集间隔 | 设置页或 `config/config.yaml` | 15s |
| 演示数据 | 设置页或 `collectors.demo.enabled` | 关闭 |
| 镜像地址 | `JF_MONITOR_IMAGE` 或 `.env` | 包内离线镜像 |

`.env` 可选，参见 `.env.example`。Prometheus 类目标可在 **设置 → Prometheus Targets** 配置。

---

## 目录结构

```text
./
  VERSION
  start.sh  stop.sh  update-server.sh  version.sh  reset-admin-password.sh
  docker-compose.yml
  .env.example
  helm/jf-monitor/
  config/                 # 配置与 Dashboard（持久化）
  data/                   # 时序与账号（持久化）
  images/                 # 离线镜像 *-linux-amd64 / *-linux-arm64
  agent/
    start.sh  stop.sh  update.sh
    agent.yaml.example
    bin/jf-agent-linux-*
  README.md
  README.zh.md
```

| 内容 | 路径 |
| --- | --- |
| 配置 | `./config/` |
| 监控数据 | `./data/metrics.db` |
| 登录账号 | `./data/auth.db` |
| 管理员恢复码 | `./data/admin-recovery.txt` |
| 离线镜像 | `./images/jf-monitor-<VERSION>-linux-*.tar.gz` |

备份保留 `config/` 与 `data/` 即可。

---

## License

MIT
