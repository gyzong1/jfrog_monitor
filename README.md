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

解压安装包后，使用包内 `helm/jf-monitor/` 与 `images/`。Agent 仍安装在 Artifactory 主机。完整说明见 [`helm/jf-monitor/README.md`](helm/jf-monitor/README.md)。

```bash
# 离线导入镜像（按实际架构选择）
gunzip -c images/jf-monitor-<VERSION>-linux-amd64.tar.gz | docker load

helm upgrade --install jf-monitor ./helm/jf-monitor \
  --namespace jf-monitor --create-namespace \
  --set image.tag=<VERSION>

# 离线且仅本机已 load 镜像时：
#   --set image.repository=jf-monitor --set image.pullPolicy=Never

kubectl -n jf-monitor port-forward svc/jf-monitor 18080:18080
```

升级使用 `helm upgrade`。数据 PVC 默认 50Gi；无动态 StorageClass 时参见 Chart 文档（`storageClass="-"` 或 `existingClaim`）。Pod 以 UID/GID `10001` 运行，PVC 需对该用户可写。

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

1. Web UI 侧栏 **在线更新** → 检查并下载更新包  
2. 在宿主机安装目录执行：

```bash
cd /opt/jf-monitor
./update-server.sh --from-online
```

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
