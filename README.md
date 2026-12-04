# JF Monitor

JFrog Artifactory 性能与安全监控。支持 Docker Compose 与 Kubernetes（Helm）部署 Server，可选在各 Artifactory 节点安装 Node Agent。

本文档为**部署与升级说明**。Docker Compose 相关命令均在安装包解压后的根目录执行。支持 **linux/amd64**、**linux/arm64**。

安装包示例：

```text
jf-monitor-<VERSION>-release.tar.gz
```

包内含 Server 镜像、Agent 二进制、Helm Chart、脚本与默认配置。Kubernetes 详细参数见 `helm/jf-monitor/README.md`。

---

## 架构

```text
┌─────────────────────────────┐     metrics / REST
│  JF Monitor Server          │ ◄──────────────── Artifactory
│  Docker 或 Kubernetes       │
│  :18080  Web UI             │
└─────────────────────────────┘
         ▲
         │ 可选 Agent :9105
┌────────┴────────┐
│  jf-agent       │  TCP / 请求日志 / 主机资源
└─────────────────┘
```

## 前置条件

| 组件 | 要求 |
| --- | --- |
| Server（Docker） | Docker 20.10+、Docker Compose v2+ |
| Server（Kubernetes） | Kubernetes 1.23+、Helm 3.8+、可用镜像与 RWO 存储 |
| Agent | Linux amd64 或 arm64；可读 Artifactory 日志目录 |
| 网络 | Server 可访问 Artifactory；若启用 Agent，Server 可访问节点 `:9105` |

---

## 1. 部署 Server（Docker Compose）

### 1.1 解压

```bash
tar xzf jf-monitor-<VERSION>-release.tar.gz
mv jf-monitor-<VERSION>-release jf-monitor
cd jf-monitor
```

版本号以包内 `VERSION` 文件为准：`cat VERSION`。

### 1.2 目录权限

容器进程以 **UID/GID `10001`** 运行。启动前在安装目录执行：

```bash
sudo chown -R 10001:10001 ./
```

仅调整挂载目录时：

```bash
sudo chown -R 10001:10001 config data
```

### 1.3 启动

离线（使用包内 `images/` 镜像）：

```bash
./start.sh
```

在线（从 Registry 拉取）：

```bash
export JF_MONITOR_IMAGE=<registry>/jf-monitor:<VERSION>
docker compose pull
./start.sh
```

### 1.4 访问与启停

- Web UI：`http://<server-ip>:18080`
- 停止：`./stop.sh`
- 版本：`./version.sh`

---

## 2. 部署 Server（Kubernetes / Helm）

解压安装包后使用包内 `helm/jf-monitor/` 与 `images/`。Chart **不含** Agent（Agent 仍装在 Artifactory 主机）。单副本（SQLite）；默认 Service 为 **ClusterIP**，不自带 Ingress。容器以 **UID/GID `10001`** 运行。

参数全集见 [`helm/jf-monitor/values.yaml`](helm/jf-monitor/values.yaml) 与 [`helm/jf-monitor/README.md`](helm/jf-monitor/README.md)。

### 2.1 从私有 Registry 安装

```bash
kubectl create namespace jf-monitor

# 按实际 Registry 创建拉取密钥（示例）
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

`--docker-server` 只填主机名，不要带仓库路径；Secret 与 Release 须在同一命名空间。

### 2.2 离线安装

须将镜像导入 **Kubernetes 节点**（本机 `docker load` 不等于节点已有镜像）：

```bash
gunzip -c images/jf-monitor-<VERSION>-linux-amd64.tar.gz | docker load   # 或 arm64

# 按环境导入节点，例如：
# kind load docker-image jf-monitor:<VERSION>
# k3d image import jf-monitor:<VERSION>

helm upgrade --install jf-monitor ./helm/jf-monitor \
  --namespace jf-monitor --create-namespace \
  --set image.repository=jf-monitor \
  --set image.tag=<VERSION> \
  --set image.pullPolicy=Never
```

| `pullPolicy` | 说明 |
| --- | --- |
| `Never` | 仅用节点本地镜像 |
| `IfNotPresent` | 节点没有时才拉取 |
| `Always` | 每次拉取 |

### 2.3 访问 UI

| 方式 | 用法 |
| --- | --- |
| ClusterIP（默认） | `kubectl -n jf-monitor port-forward svc/jf-monitor 18080:18080` → `http://127.0.0.1:18080` |
| NodePort | `--set service.type=NodePort --set service.nodePort=31808` → `http://<节点IP>:31808` |
| LoadBalancer | `--set service.type=LoadBalancer` |
| Ingress | 集群已有 Ingress Controller 时 `--set ingress.enabled=true` |

### 2.4 持久化

| PVC | 容器路径 | 默认容量 |
| --- | --- | --- |
| config | `/app/config` | `1Gi` |
| data | `/app/data` | `50Gi` |

| `persistence.*.storageClass` | 含义 |
| --- | --- |
| `""`（默认） | 使用集群默认 StorageClass |
| 具体名称 | 指定 SC |
| `"-"` | 关闭动态供给，配合静态 PV |
| 配合 `existingClaim` | 使用已有 PVC |

演示可 `--set persistence.config.enabled=false --set persistence.data.enabled=false`（`emptyDir`，重启丢数据）。首次启动会向空 PVC 写入默认配置；之后 upgrade **不覆盖** PVC 内容。PVC 需对 UID `10001` 可写。

### 2.5 常用参数与 values 示例

| 键 | 默认 | 说明 |
| --- | --- | --- |
| `image.repository` / `tag` | Chart 内默认 / `appVersion` | 镜像 |
| `image.pullPolicy` | `IfNotPresent` | 离线常用 `Never` |
| `imagePullSecrets` | `[]` | 私有仓库拉取 |
| `service.type` / `nodePort` | `ClusterIP` / `31808` | 暴露方式 |
| `ingress.enabled` | `false` | 需已有 Ingress Controller |
| `persistence.data.size` | `50Gi` | 数据盘 |
| `podSecurityContext` | UID/GID/`fsGroup` `10001` | 非 root |
| `demoMode` | `false` | 演示数据 |

```yaml
# my-values.yaml 示例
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

### 2.6 升级与卸载

K8s 环境用 `helm upgrade` 换镜像，**不要**使用宿主机 `update-server.sh`。

```bash
helm upgrade --install jf-monitor ./helm/jf-monitor -n jf-monitor \
  --set image.repository=<registry>/jf-monitor \
  --set image.tag=<VERSION> \
  --set imagePullSecrets[0].name=jf-monitor-regcred

helm uninstall jf-monitor -n jf-monitor
# PVC 默认保留；确认无用后再删：
kubectl -n jf-monitor delete pvc -l app.kubernetes.io/instance=jf-monitor
```

---

## 3. 配置 Artifactory 连接

1. 打开 Web UI → **设置 → Artifactory 集群**
2. 添加集群与节点：填写 URL、Token；若已部署 Agent，填写 `http://<node-ip>:9105`
3. 顶栏选择集群与节点范围后保存；下一轮采集生效，无需重启服务

也可编辑宿主机 `config/config.yaml`（挂载持久化）。

---

## 4. 部署 Node Agent（可选）

在每个需采集主机侧指标的 Artifactory 节点上部署。使用安装包中的 `agent/` 目录。

### 4.1 Artifactory 前置

**开启 metrics**（编辑 `$ARTIFACTORY_HOME/var/etc/system.yaml`，保存后重启 Artifactory）：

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

**S3 / 连接池日志（可选）**：在 `$ARTIFACTORY_HOME/var/etc/artifactory/logback.xml` 的 `</configuration>` 前增加：

```xml
<appender name="connectionpool" class="ch.qos.logback.core.rolling.RollingFileAppender">
  <File>${log.dir}/artifactory-connectionpool.log</File>
  <rollingPolicy class="org.jfrog.common.logging.logback.rolling.FixedWindowWithDateRollingPolicy">
    <FileNamePattern>${log.dir.archived}/artifactory-connectionpool.%i.log.gz</FileNamePattern>
    <maxIndex>10</maxIndex>
  </rollingPolicy>
  <triggeringPolicy class="ch.qos.logback.core.rolling.SizeBasedTriggeringPolicy">
    <MaxFileSize>25MB</MaxFileSize>
  </triggeringPolicy>
  <encoder class="ch.qos.logback.core.encoder.LayoutWrappingEncoder">
    <layout class="org.jfrog.common.logging.logback.layout.BackTracePatternLayout">
      <pattern>%date{yyyy-MM-ddTHH:mm:ss.SSS, UTC}Z [jfrt ] [%-5p] [%-16X{uber-trace-id}] [%-30.30(%c{3}:%L)] [%-20.20thread] - %m%n</pattern>
    </layout>
  </encoder>
</appender>
<logger name="org.apache.http.impl.conn.PoolingHttpClientConnectionManager" additivity="false">
  <level value="Debug"/>
  <appender-ref ref="connectionpool"/>
</logger>
```

此项无需重启 Artifactory。

### 4.2 配置与启动

```bash
cd agent
cp agent.yaml.example agent.yaml
# 按本机路径修改 agent.yaml 中的日志文件路径
./start.sh
```

二进制：

| 文件 | 架构 |
| --- | --- |
| `bin/jf-agent-linux-amd64` | x86_64 |
| `bin/jf-agent-linux-arm64` | aarch64 |

```bash
./stop.sh
curl -s http://127.0.0.1:9105/health
```

在 Server 对应节点配置：`agent_url: http://<node-ip>:9105`。

---

## 5. 升级

升级保留 `config/`、`data/` 与各节点 `agent.yaml`；更新 Server 镜像与 Agent 二进制。

### 5.1 Docker Compose — 在线更新

适用于宿主机安装包（Kubernetes 请用 `helm upgrade`）。

1. 打开 Web UI 侧栏 **在线更新**，填写厂商提供的 **更新通道 Token** 并保存  
2. **检查更新** → **下载更新包**  
3. 在宿主机安装目录执行：

```bash
cd /opt/jf-monitor
./update-server.sh --from-online
```

也可通过环境变量注入 Token（优先于页面配置）：`JF_MONITOR_UPDATE_TOKEN`。

### 5.2 Docker Compose — 离线包升级

```bash
tar xzf jf-monitor-<VERSION>-release.tar.gz -C /tmp
cd /opt/jf-monitor
./update-server.sh --from /tmp/jf-monitor-<VERSION>-release
```

从 Registry 升级：

```bash
export JF_MONITOR_IMAGE=<registry>/jf-monitor:<VERSION>
./update-server.sh
```

升级后如遇权限问题，再次执行：`sudo chown -R 10001:10001 ./`

### 5.3 升级 Agent

```bash
cd /opt/jf-monitor/agent
./update.sh --from /tmp/jf-monitor-<VERSION>-release/agent
```

Server 与 Agent 可分别升级；大版本建议同步。回退时解压旧包，同样使用 `update-server.sh --from <目录>`。

---

## 6. 常用配置

| 项 | 方式 | 默认 |
| --- | --- | --- |
| Web 端口 | `.env` 中 `JF_MONITOR_PORT`，或修改 `docker-compose.yml` | 18080 |
| 集群 / 节点 | 设置页或 `config/config.yaml` | 启动后配置 |
| 采集间隔 | 设置页或 `config/config.yaml` | 15s |
| 演示数据 | 设置页或 `collectors.demo.enabled` | 关闭 |
| 镜像地址 | `JF_MONITOR_IMAGE` 或 `.env` | 使用包内离线镜像 |

`.env` 可选，参见 `.env.example`。

Prometheus 类 `/metrics` 端点可在 **设置 → Prometheus Targets** 或 `config/config.yaml` 中配置。

---

## 7. 安装目录结构

```text
./
  VERSION
  start.sh / stop.sh / update-server.sh / version.sh
  docker-compose.yml
  .env.example
  helm/jf-monitor/
  config/                  # 配置与 Dashboard（持久化）
  data/                    # 时序数据（持久化）
  images/                  # 离线镜像 *-linux-amd64 / *-linux-arm64
  agent/
    start.sh / stop.sh / update.sh
    agent.yaml.example
    bin/jf-agent-linux-*
  README.md
```

| 内容 | 路径 |
| --- | --- |
| 配置 | `./config/` |
| 监控数据 | `./data/metrics.db` |
| 离线镜像 | `./images/jf-monitor-<VERSION>-linux-*.tar.gz` |

备份时保留 `config/` 与 `data/` 即可。

---

## License

MIT
