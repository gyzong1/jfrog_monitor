# JF Monitor

> Language: **English** | [中文（简体）](README.zh.md)

Performance and security monitoring for **JFrog Artifactory** (and optional Xray). Collection, storage, and dashboards run in a single service—no separate Prometheus or Grafana.

| | |
| --- | --- |
| **Delivery** | Release archive `jf-monitor-<VERSION>-release.tar.gz` (Server image, Agent, Helm Chart, scripts) |
| **Architectures** | linux/amd64 · linux/arm64 |
| **Deploy** | Docker Compose or Kubernetes (Helm) |
| **Optional** | Node Agent on each Artifactory host (host / request / TCP metrics, etc.) |
| **Internal docs** | Repo [`internal/`](internal/README.md) (dev guide, metrics notes, backlog; **not** shipped in the install package) |
| **Product intro** | Source repo [`docs/index.html`](docs/index.html) (**not** shipped; open in a browser; HTML is pre-built—after editing Markdown run `python3 docs/build-pages.py`) |

---

## Contents

- [Architecture](#architecture)
- [Capabilities](#capabilities)
- [Prerequisites](#prerequisites)
- [Quick start (Docker Compose)](#quick-start-docker-compose)
- [Kubernetes (Helm)](#kubernetes-helm)
- [Login and accounts](#login-and-accounts)
- [Configure Artifactory](#configure-artifactory)
- [Node Agent (optional)](#node-agent-optional)
- [Upgrade](#upgrade)
- [Common settings](#common-settings)
- [Directory layout](#directory-layout)

---

## Architecture

### Topology

```mermaid
%%{init: {"theme": "dark", "flowchart": {"curve": "basis", "padding": 14}}}%%
flowchart LR
  subgraph Users["Ops / Eng"]
    Browser["Browser"]
  end

  subgraph Server["JF Monitor Server"]
    UI["Web UI :18080"]
    API["FastAPI /api"]
    TSDB[("SQLite<br/>metrics · auth")]
    UI --- API
    API --- TSDB
  end

  subgraph Cluster["Artifactory cluster"]
    AF1["Node A"]
    AF2["Node B"]
    AG1["jf-agent :9105"]
    AG2["jf-agent :9105"]
    AF1 -.-> AG1
    AF2 -.-> AG2
  end

  Browser -->|"HTTPS / HTTP"| UI
  API -->|"metrics · REST · Xray"| AF1
  API -->|"metrics · REST · Xray"| AF2
  API -.->|"optional scrape /metrics"| AG1
  API -.->|"optional scrape /metrics"| AG2
```

### Data flow

```mermaid
%%{init: {"theme": "dark", "flowchart": {"curve": "basis", "padding": 14}}}%%
flowchart TB
  subgraph Sources["Sources"]
    AF["Artifactory<br/>Ping · /metrics · REST"]
    XR["Xray<br/>Violations · vulns"]
    AG["Node Agent :9105<br/>CPU · disk · requests · TCP"]
    PROM["Any Prometheus<br/>/metrics"]
  end

  subgraph Core["JF Monitor (single process)"]
    SCH["Scheduler<br/>interval scrapes"]
    COL["Collectors"]
    DB[("TSDB / SQLite")]
    WEB["React Dashboard<br/>YAML panels"]
    SCH --> COL --> DB --> WEB
  end

  AF --> COL
  XR --> COL
  AG --> COL
  PROM --> COL
```

### Components

| Component | Role | Where |
| --- | --- | --- |
| **Server** | Scrape scheduling, SQLite storage, REST API, Web UI | Docker / Kubernetes |
| **Node Agent** (optional) | Host resources, request logs, TCP and other node metrics; **pull-based**, no push | Each Artifactory host |
| **Config** | Clusters, nodes, scrape intervals, panel YAML | `config/` (PVC / host mount) |
| **Data** | Time-series samples, login accounts, recovery codes | `data/` (PVC / host mount) |

Containers run as non-root **UID/GID `10001`**. The Server must reach Artifactory (and `:9105` when Agents are enabled).

---

## Capabilities

- **Performance**: QPS, traffic, thread / DB / connection pools, disk and Filestore, storage overview and growth reports
- **Health**: Node ping, version, availability timeline; filter by cluster / node; Artifactory health & tuning report (HTML / PDF / JSON + AI brief)
- **Security (Xray, optional)**: Violation overview, Watch / project distribution, severity and type, EOL / malware, Issue lookup, scheduled report export
- **Platform**: Dedicated pages for Access / Projects / Federation (RTFS); metric query
- **Extensible**: YAML dashboards; extra Prometheus `/metrics` targets
- **Ops**: Multi-user login, online/offline upgrades, Helm install; optional Support Bundle offline analysis (`features.support_bundle`, off by default)

---

## Prerequisites

| Scenario | Requirements |
| --- | --- |
| Docker Compose | Docker 20.10+, Compose v2+ |
| Kubernetes | K8s 1.23+, Helm 3.8+, reachable image and RWO storage |
| Agent | Linux amd64/arm64; readable Artifactory log directories |
| Network | Server → Artifactory; if Agent enabled, Server → node `:9105` |

Release example: `jf-monitor-<VERSION>-release.tar.gz`. Version is in the package `VERSION` file: `cat VERSION`.

---

## Quick start (Docker Compose)

Typical first deploy on an internal network. Run these from the **unpacked release root**.

```bash
# 1. Unpack
tar xzf jf-monitor-<VERSION>-release.tar.gz
mv jf-monitor-<VERSION>-release jf-monitor
cd jf-monitor

# 2. Directory ownership (container UID 10001)
sudo chown -R 10001:10001 ./

# 3. Start (offline: use images/ in the package)
./start.sh

# 4. Access
# Browser → http://<server-ip>:18080
```

| Action | Command / URL |
| --- | --- |
| Web UI | `http://<server-ip>:18080` |
| Default account | `admin` / `password` (**change password on first login**) |
| Stop | `./stop.sh` |
| Version | `./version.sh` |

---

## Kubernetes (Helm)

Use `helm/jf-monitor/` from the package. The Chart does **not** include the Agent (still install on Artifactory hosts). Single replica (SQLite); Service defaults to **ClusterIP**. Full options: `helm/jf-monitor/values.yaml` and [helm/jf-monitor/README.md](helm/jf-monitor/README.md) ([中文（简体）](helm/jf-monitor/README.zh.md)).

### Install from a private registry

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

> `--docker-server` is the hostname only (no repository path). Secret and Release must be in the same namespace.

### Offline install

Import the image onto **Kubernetes nodes** (local `docker load` ≠ image present on nodes):

```bash
gunzip -c images/jf-monitor-<VERSION>-linux-amd64.tar.gz | docker load   # or arm64
# Then load onto nodes, e.g. kind load / k3d image import …

helm upgrade --install jf-monitor ./helm/jf-monitor \
  -n jf-monitor --create-namespace \
  --set image.repository=jf-monitor \
  --set image.tag=<VERSION> \
  --set image.pullPolicy=Never
```

### Access the UI

| Method | Usage |
| --- | --- |
| ClusterIP (default) | `kubectl -n jf-monitor port-forward svc/jf-monitor 18080:18080` → `http://127.0.0.1:18080` |
| NodePort | `--set service.type=NodePort --set service.nodePort=31808` |
| LoadBalancer / Ingress | `--set service.type=LoadBalancer` / `--set ingress.enabled=true` |

### Persistence and common values

| PVC | Path | Default size |
| --- | --- | --- |
| config | `/app/config` | `1Gi` |
| data | `/app/data` | `50Gi` |

| Key | Notes |
| --- | --- |
| `image.repository` / `tag` | Image |
| `image.pullPolicy` | Often `Never` for offline |
| `persistence.data.size` | Data volume |
| `demoMode` | Demo data |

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

Upgrade with `helm upgrade` and a new image tag (**do not** run `update-server.sh` on nodes). Uninstall:

```bash
helm uninstall jf-monitor -n jf-monitor
# PVCs are kept by default; delete when unused:
kubectl -n jf-monitor delete pvc -l app.kubernetes.io/instance=jf-monitor
```

First start seeds empty PVCs with defaults; later upgrades **do not** overwrite PVC contents. PVCs must be writable by UID `10001`.

---

## Login and accounts

The Web UI and `/api/*` (except health, login, and recovery) require login. Sessions use an HttpOnly cookie; default idle timeout is **8 hours** (configurable in Settings).

| Item | Notes |
| --- | --- |
| Default user | `admin` (built-in, cannot be deleted) |
| Default password | `password` → must change on first login |
| Password rules | ≥8 chars, upper + lower + digit + special; not equal to username or default password |
| Recovery code | Written at start to `data/admin-recovery.txt` (prefer `chmod 600`; do not commit) |
| Multi-user | Settings → Security → Users; roles: admin / user; max 50 |

Five consecutive failures lock for about 60 seconds. If you forget the password:

1. Login page → “Use recovery code” to reset built-in admin (then change password again)
2. Docker Compose: `./reset-admin-password.sh`
3. Kubernetes:

```bash
kubectl -n jf-monitor exec -it deploy/jf-monitor -- \
  python -m app.tools.reset_admin_password --data-dir /app/data
```

---

## Configure Artifactory

1. Open Web UI → **Settings → Artifactory clusters**
2. Add clusters and nodes: URL, token; if Agent is installed, set `http://<node-ip>:9105`
3. Choose cluster / node scope in the top bar and save; the next scrape picks it up—no restart

You can also edit host-mounted `config/config.yaml`.

### UI language

In **Settings → Appearance**, choose **中文** or **English**. The choice is stored as `ui.language` (`zh` | `en`, default `zh`) in `config.yaml`, applied to the Web UI, dashboards, API catalog labels, progress text, and HTML/PDF reports.

```yaml
ui:
  theme: light
  language: zh   # or en
```

---

## Node Agent (optional)

Install on Artifactory nodes that need host-side metrics, using `agent/` from the package.

### Artifactory prerequisites

Enable metrics in `$ARTIFACTORY_HOME/var/etc/system.yaml`, then **restart Artifactory**:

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

(Optional) S3 / connection-pool logs: add a `connectionpool` appender before `</configuration>` in `logback.xml` (see the full example in the release package or ops docs); no restart required for that change.

### Install and start

```bash
cd agent
cp agent.yaml.example agent.yaml
# Adjust log file paths for this host
./start.sh

./stop.sh
curl -s http://127.0.0.1:9105/health
```

| Binary | Arch |
| --- | --- |
| `bin/jf-agent-linux-amd64` | x86_64 |
| `bin/jf-agent-linux-arm64` | aarch64 |

On the Server, configure the matching node with `agent_url: http://<node-ip>:9105`.

---

## Upgrade

Keep `config/`, `data/`, and each node’s `agent.yaml`; update only the Server image and Agent binaries.

### Docker Compose

**Online update**

1. Web UI sidebar **Online update** → set channel URL / token → check and download  
2. On the host install directory:

```bash
cd /opt/jf-monitor
./update-server.sh --from-online
```

Env vars take precedence: `JF_MONITOR_UPDATE_URL`, `JF_MONITOR_UPDATE_TOKEN`.

**Offline package / registry**

```bash
# Offline package
tar xzf jf-monitor-<VERSION>-release.tar.gz -C /tmp
cd /opt/jf-monitor
./update-server.sh --from /tmp/jf-monitor-<VERSION>-release

# Registry
export JF_MONITOR_IMAGE=<registry>/jf-monitor:<VERSION>
./update-server.sh
```

If ownership breaks after upgrade: `sudo chown -R 10001:10001 ./`

**Agent**

```bash
cd /opt/jf-monitor/agent
./update.sh --from /tmp/jf-monitor-<VERSION>-release/agent
```

Server and Agent can be upgraded independently; keep them in sync for major versions.

### Kubernetes

Use `helm upgrade` (see above). Do not use host `update-server.sh`.

---

## Common settings

| Item | How | Default |
| --- | --- | --- |
| Web port | `.env` → `JF_MONITOR_PORT` or edit `docker-compose.yml` | `18080` |
| Idle timeout | Settings → Security | 8 hours |
| Clusters / nodes | Settings or `config/config.yaml` | Configure after start |
| Scrape interval | Settings or `config/config.yaml` | 15s |
| Demo data | Settings or `collectors.demo.enabled` | Off |
| Image | `JF_MONITOR_IMAGE` or `.env` | Offline images in package |

`.env` is optional; see `.env.example`. Extra Prometheus targets: **Settings → Prometheus Targets**.

---

## Directory layout

```text
./
  VERSION
  start.sh  stop.sh  update-server.sh  version.sh  reset-admin-password.sh
  docker-compose.yml
  .env.example
  helm/jf-monitor/
  config/                 # Config and dashboards (persistent)
  data/                   # Time series and accounts (persistent)
  images/                 # Offline images *-linux-amd64 / *-linux-arm64
  agent/
    start.sh  stop.sh  update.sh
    agent.yaml.example
    bin/jf-agent-linux-*
  README.md
  README.zh.md
```

| Content | Path |
| --- | --- |
| Config | `./config/` |
| Metrics DB | `./data/metrics.db` |
| Auth DB | `./data/auth.db` |
| Admin recovery code | `./data/admin-recovery.txt` |
| Offline images | `./images/jf-monitor-<VERSION>-linux-*.tar.gz` |

Backing up `config/` and `data/` is enough.

---

## License

MIT
