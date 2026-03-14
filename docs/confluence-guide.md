# Kubernetes + OpenTelemetry Observability Lab — Setup Guide

**Audience:** Solutions Architects and technical practitioners who want hands-on experience with Kubernetes, OpenTelemetry, and Splunk Observability Cloud.

**What you'll build:** A local Kubernetes cluster running a Java application and MySQL, fully instrumented with OpenTelemetry, forwarding traces, metrics, and logs to Splunk Observability Cloud.

**Time required:** ~2–3 hours end to end (mostly waiting for pods to start)

---

## Table of Contents

1. [Background and Architecture](#1-background-and-architecture)
2. [Prerequisites](#2-prerequisites)
3. [Phase 1 — Cluster Setup](#3-phase-1--cluster-setup)
4. [Phase 2 — Deploy Sample Applications](#4-phase-2--deploy-sample-applications)
5. [Phase 3 — Deploy the OTel Collector](#5-phase-3--deploy-the-otel-collector)
6. [Phase 4 — Java Auto-Instrumentation](#6-phase-4--java-auto-instrumentation)
7. [Phase 5 — End-to-End Validation](#7-phase-5--end-to-end-validation)
8. [Appendix A — Cloud Provider Variants](#appendix-a--cloud-provider-variants)
9. [Appendix B — Troubleshooting](#appendix-b--troubleshooting)
10. [Appendix C — Glossary](#appendix-c--glossary)

---

## 1. Background and Architecture

### What is OpenTelemetry?

OpenTelemetry (OTel) is a vendor-neutral, CNCF-graduated framework for collecting observability signals — **traces**, **metrics**, and **logs** — from applications and infrastructure. It consists of:

- **SDKs / auto-instrumentation agents** — libraries that instrument your application code
- **OTel Collector** — a standalone process that receives, processes, and exports telemetry to any backend

The key value of OTel is that you instrument once and can route signals to any compatible backend (Splunk, Datadog, Grafana, Jaeger, etc.) by changing the Collector's exporter configuration — not your application.

### Lab Architecture

```
┌─────────────────────────────────────────────────────┐
│  Kubernetes Cluster (kind)                          │
│                                                     │
│  ┌──────────────┐   OTLP (gRPC)   ┌─────────────┐  │
│  │  PetClinic   │────────────────▶│  OTel Agent │  │
│  │  (Java app)  │                 │ (DaemonSet) │  │
│  └──────────────┘                 └──────┬──────┘  │
│                                          │          │
│  ┌──────────────┐  Prometheus scrape      │          │
│  │    MySQL     │────────────────────────┘          │
│  │  + exporter  │                         │          │
│  └──────────────┘                         │          │
│                                           │          │
│  ┌──────────────────────────────┐         │          │
│  │  Cluster Receiver (Deploy)   │─────────┘          │
│  │  K8s API metrics             │                    │
│  └──────────────────────────────┘                    │
└────────────────────────────┬────────────────────────┘
                             │ HTTPS
                             ▼
              Splunk Observability Cloud
              ┌──────────┬─────────────────┬──────────────┐
              │   APM    │  Infrastructure  │ Log Observer │
              │ (traces) │   (metrics)      │   (logs)     │
              └──────────┴─────────────────┴──────────────┘
```

### Signal Flow Summary

| Signal | Produced by | Collected by | Destination |
|--------|-------------|--------------|-------------|
| Traces | Java OTel agent (auto-instrumentation) | OTel Collector Agent | Splunk APM |
| JVM metrics | Java OTel agent | OTel Collector Agent | Splunk Infrastructure |
| MySQL metrics | mysqld-exporter (Prometheus) | OTel Collector Agent | Splunk Infrastructure |
| K8s cluster metrics | K8s API | Cluster Receiver | Splunk Infrastructure |
| Container logs | Node filesystem | OTel Collector Agent | Splunk Log Observer |

---

## 2. Prerequisites

### Tools

Install the following on your workstation before starting:

| Tool | Minimum Version | Install |
|------|----------------|---------|
| Docker Desktop | 24+ | https://docs.docker.com/get-docker/ |
| kind | 0.23+ | `brew install kind` |
| kubectl | 1.29+ | `brew install kubectl` |
| Helm | 3.14+ | `brew install helm` |
| git | any | `brew install git` |

Verify everything is installed:

```bash
docker --version && kind --version && kubectl version --client && helm version
```

### Splunk Observability Cloud

You will need:
- A **Splunk Observability Cloud** organisation (org)
- An **ingest access token** — found in **Settings → Access Tokens → Create Token** (token type: Ingest)
- Your **realm** — the region code shown in your browser URL, e.g. `us1`, `eu0`, `us2`

> **Note:** Keep your access token handy. You will enter it once in Phase 3 and it is never stored in the git repository.

### Clone the Lab Repository

```bash
git clone <repository-url> k8s-roadmap
cd k8s-roadmap
```

---

## 3. Phase 1 — Cluster Setup

**Goal:** Stand up a local 3-node Kubernetes cluster using kind.

**Why kind?** kind (Kubernetes IN Docker) runs each K8s node as a Docker container. It is fast to create and destroy, supports multi-node topologies, and closely mirrors production cluster behaviour for networking and scheduling purposes.

### Node Topology

The cluster uses three nodes with distinct roles, enforced by labels:

| Node | Role | Label | Workloads |
|------|------|-------|-----------|
| control-plane | Schedules workloads | — | K8s system components |
| worker-1 | Application | `workload=apps` | PetClinic, MySQL |
| worker-2 | Observability | `workload=observability` | OTel Collector (Cluster Receiver) |

Separating workloads onto dedicated nodes prevents the Collector from competing for CPU and memory with the instrumented applications — an important practice in production observability deployments.

### Create the Cluster

```bash
kind create cluster --config phase-01-cluster-setup/kind-config.yaml
```

Confirm your context is set:

```bash
kubectl config current-context
# Expected: kind-k8s-roadmap
```

Verify all nodes are Ready:

```bash
kubectl get nodes -o wide
```

### Create Namespaces

```bash
kubectl create namespace apps
kubectl create namespace monitoring
```

All application workloads will run in `apps`. All observability tooling will run in `monitoring`.

> **Estimated time:** 3–5 minutes

---

## 4. Phase 2 — Deploy Sample Applications

**Goal:** Deploy the Spring PetClinic Java application and MySQL into the `apps` namespace.

### About the Applications

**Spring PetClinic** is a standard Spring Boot + Spring Data JPA application widely used in observability demonstrations. It uses Hibernate to query MySQL via JDBC and exposes Spring Actuator endpoints (`/actuator/health`) for health checking.

**MySQL** is deployed via the Bitnami Helm chart, which includes a `mysqld-exporter` sidecar that exposes Prometheus-formatted database metrics on port `9104`. The OTel Collector will scrape these metrics in Phase 3.

### Add the Bitnami Helm Repository

```bash
helm repo add bitnami https://charts.bitnami.com/bitnami
helm repo update
```

### Deploy MySQL

```bash
helm upgrade --install mysql bitnami/mysql \
  --namespace apps \
  --values helm/mysql-values.yaml
```

Wait for MySQL to be ready (~60–90 seconds):

```bash
kubectl rollout status statefulset/mysql -n apps
```

### Deploy PetClinic

```bash
kubectl apply -f phase-02-sample-apps/k8s/petclinic-deployment.yaml
kubectl apply -f phase-02-sample-apps/k8s/petclinic-service.yaml
```

PetClinic runs Flyway/DDL migrations against MySQL on first startup. Allow up to 2 minutes:

```bash
kubectl rollout status deployment/petclinic -n apps
```

Stream logs to watch the startup:

```bash
kubectl logs -n apps -l app=petclinic -f
# Wait for: Started PetClinicApplication in X seconds
```

### Verify

```bash
kubectl get pods -n apps
# mysql-0              2/2   Running   (2/2 because of mysqld-exporter sidecar)
# petclinic-xxx-xxx    1/1   Running
```

Access the application via port-forward:

```bash
kubectl port-forward svc/petclinic 8080:80 -n apps
```

Open http://localhost:8080 — you should see the PetClinic home page.

> **Estimated time:** 5–10 minutes

---

## 5. Phase 3 — Deploy the OTel Collector

**Goal:** Deploy the Splunk distribution of the OpenTelemetry Collector, configured to collect all telemetry signals from the cluster and forward them to Splunk Observability Cloud.

### About the Collector Deployment

The Helm chart deploys two components:

**Agent (DaemonSet)** — one pod runs on every node. Each Agent pod:
- Listens on OTLP gRPC port `4317` for traces and metrics pushed from applications
- Reads container logs from the node's filesystem (`/var/log/pods/`)
- Collects host-level metrics (CPU, memory, disk, network)
- Scrapes the MySQL Prometheus exporter at `mysql-metrics.apps.svc.cluster.local:9104`

**Cluster Receiver (Deployment)** — a single pod that polls the Kubernetes API for cluster-wide resource metrics (node status, pod counts, namespace resource quotas).

### Add the Helm Repository

```bash
helm repo add splunk-otel-collector-chart \
  https://signalfx.github.io/splunk-otel-collector-chart
helm repo update
```

### Configure Your Credentials

Copy the secret values template and fill in your Splunk realm and access token:

```bash
cp helm/splunk-otel-collector-secret-values.yaml.template \
   helm/splunk-otel-collector-secret-values.yaml
```

Edit `helm/splunk-otel-collector-secret-values.yaml`:

```yaml
splunkObservability:
  realm: "us1"                # Your realm, e.g. us1, eu0, us2
  accessToken: "abc123..."    # Your Splunk ingest access token
```

> **Important:** This file is listed in `.gitignore` and will not be committed. Never add your access token to any versioned file.

### Install the Collector

```bash
helm upgrade --install splunk-otel-collector \
  splunk-otel-collector-chart/splunk-otel-collector \
  --namespace monitoring \
  --create-namespace \
  --values helm/splunk-otel-collector-values.yaml \
  --values helm/splunk-otel-collector-secret-values.yaml
```

Watch the rollout:

```bash
kubectl rollout status daemonset/splunk-otel-collector-agent -n monitoring
kubectl rollout status deployment/splunk-otel-collector-k8s-cluster-receiver -n monitoring
```

### Verify

```bash
kubectl get pods -n monitoring
# Three agent pods (one per node) + one cluster-receiver pod should all be Running
```

Check the agent logs for errors:

```bash
kubectl logs -n monitoring -l app=splunk-otel-collector-agent --tail=30
# Look for: Everything is ready.
```

### Validate Early Signals in Splunk

Without any application instrumentation yet, two signal types are already flowing:

1. **Infrastructure → Kubernetes** — Your cluster `k8s-roadmap` should appear within ~2 minutes
2. **Log Observer** (filter `k8s.cluster.name = k8s-roadmap`) — Container logs from all running pods

> **Estimated time:** 5–10 minutes

---

## 6. Phase 4 — Java Auto-Instrumentation

**Goal:** Attach the OpenTelemetry Java agent to PetClinic without modifying its source code or Docker image, using the OTel Operator.

### How the Operator Works

The OTel Operator is a Kubernetes controller that watches for pods annotated with `instrumentation.opentelemetry.io/inject-java: "true"`. When it sees such a pod:

1. It injects an **init container** that copies the Java agent JAR into a shared volume
2. It sets `JAVA_TOOL_OPTIONS=-javaagent:/otel-auto-instrumentation-java/javaagent.jar` on the application container
3. The JVM loads the agent at startup, which instruments Spring MVC, JDBC, HikariCP, and the JVM itself via bytecode injection

The `Instrumentation` custom resource (CR) defines *how* to instrument — the OTLP endpoint, sampler, propagators, and resource attributes like `service.name`.

### Step 1 — Install cert-manager

The OTel Operator uses Kubernetes admission webhooks, which require TLS certificates. cert-manager provisions these automatically.

```bash
helm repo add jetstack https://charts.jetstack.io
helm repo update

helm upgrade --install cert-manager jetstack/cert-manager \
  --namespace cert-manager \
  --create-namespace \
  --set crds.enabled=true

kubectl rollout status deployment/cert-manager -n cert-manager
```

### Step 2 — Enable the OTel Operator

The Operator is already enabled in `helm/splunk-otel-collector-values.yaml` (`operator.enabled: true`). Re-run the Collector upgrade to deploy it:

```bash
helm upgrade --install splunk-otel-collector \
  splunk-otel-collector-chart/splunk-otel-collector \
  --namespace monitoring \
  --values helm/splunk-otel-collector-values.yaml \
  --values helm/splunk-otel-collector-secret-values.yaml

kubectl rollout status deployment/splunk-otel-collector-operator -n monitoring
```

Verify the Instrumentation CRD is registered:

```bash
kubectl get crd instrumentations.opentelemetry.io
```

### Step 3 — Apply the Instrumentation CR

```bash
kubectl apply -f phase-04-java-instrumentation/k8s/instrumentation.yaml
kubectl get instrumentation -n apps
```

The CR configures:
- **Endpoint:** `http://$(SPLUNK_OTEL_AGENT):4317` — routes to the agent on the same node (node IP injected via K8s downward API)
- **`service.name`:** `petclinic`
- **`deployment.environment`:** `lab`
- **Exporters:** traces, metrics, and logs all via OTLP

### Step 4 — Restart PetClinic

The annotation is already present in the deployment manifest. Apply and restart:

```bash
kubectl apply -f phase-02-sample-apps/k8s/petclinic-deployment.yaml
kubectl rollout restart deployment/petclinic -n apps
kubectl rollout status deployment/petclinic -n apps
```

### Step 5 — Confirm Injection

```bash
kubectl describe pod -n apps -l app=petclinic | grep -A5 "Init Containers"
# Expected: opentelemetry-auto-instrumentation-java init container listed

kubectl exec -n apps deploy/petclinic -- env | grep JAVA_TOOL_OPTIONS
# Expected: JAVA_TOOL_OPTIONS=-javaagent:/otel-auto-instrumentation-java/javaagent.jar

kubectl logs -n apps -l app=petclinic | grep -i "opentelemetry\|javaagent"
# Expected: [otel.javaagent] OpenTelemetry Java agent X.X.X started
```

> **Estimated time:** 10–15 minutes

---

## 7. Phase 5 — End-to-End Validation

**Goal:** Confirm all three signal types are flowing correctly into Splunk Observability Cloud.

### Generate Traffic

Open two terminals.

**Terminal 1:**
```bash
kubectl port-forward svc/petclinic 8080:80 -n apps
```

**Terminal 2:**
```bash
./phase-05-validation/scripts/generate-traffic.sh 30
```

The script sends 30 rounds of requests across 5 endpoints, including an intentional `/oups` error to produce error spans.

### Validation Checklist

#### APM — Service Map
Navigate to **APM → Service Map**, environment: `lab`

- [ ] `petclinic` service is visible
- [ ] Arrow from `petclinic` → `mysql` (auto-detected from JDBC spans)

#### APM — Trace Detail
Navigate to **APM → Traces**, filter `service.name = petclinic`

- [ ] Root span: `GET /owners` (Spring MVC)
- [ ] Child JDBC spans with `db.system=mysql`, `db.name=petclinic`, `db.statement` populated
- [ ] Resource attributes: `deployment.environment=lab`, `service.version=3.3.0`
- [ ] Error spans from `GET /oups` with HTTP 500 status and exception detail

#### Infrastructure — Kubernetes
Navigate to **Infrastructure → Kubernetes Navigator**

- [ ] Cluster `k8s-roadmap` with 3 nodes
- [ ] Pods `petclinic` and `mysql-0` visible under `apps` namespace
- [ ] CPU and memory charts populated

#### Infrastructure — JVM Metrics
Search **Metrics → Metric Finder** for `jvm.`

- [ ] `jvm.memory.used`, `jvm.gc.duration`, `jvm.threads.count` present
- [ ] All tagged `service.name=petclinic`

#### Infrastructure — MySQL Metrics
Search **Metrics → Metric Finder** for `mysql_`

- [ ] `mysql_global_status_queries`, `mysql_global_status_connections` present

#### Log Observer
Filter `k8s.cluster.name = k8s-roadmap`

- [ ] Logs from `petclinic` and `mysql-0` visible
- [ ] PetClinic log lines contain `trace_id` field
- [ ] Clicking **View Trace** from a log line navigates to the correlated trace in APM

### Confirming Collector Export Health

```bash
kubectl port-forward -n monitoring \
  $(kubectl get pod -n monitoring -l app=splunk-otel-collector-agent -o name | head -1) \
  8888:8888

curl -s http://localhost:8888/metrics \
  | grep -E "otelcol_exporter_sent|otelcol_exporter_send_failed"
```

`otelcol_exporter_send_failed_*` should be `0`. Any non-zero value indicates an export problem (check token/realm).

---

## Appendix A — Cloud Provider Variants

The only step that differs between this local lab and a cloud deployment is cluster creation. All Helm, kubectl, and OTel steps are identical after the cluster is up.

**EKS (AWS)**
```bash
eksctl create cluster --name k8s-roadmap --nodes 2 --region us-east-1
aws eks update-kubeconfig --name k8s-roadmap --region us-east-1
```

**GKE (GCP)**
```bash
gcloud container clusters create k8s-roadmap --num-nodes 2 --zone us-central1-a
gcloud container clusters get-credentials k8s-roadmap --zone us-central1-a
```

**AKS (Azure)**
```bash
az aks create --resource-group myRG --name k8s-roadmap --node-count 2
az aks get-credentials --resource-group myRG --name k8s-roadmap
```

> **Note:** On cloud providers, `kubectl port-forward` can be replaced with a proper `LoadBalancer` service or Ingress. The OTel Collector config and Helm values remain the same.

---

## Appendix B — Troubleshooting

### No traces in Splunk APM

| Check | Command |
|-------|---------|
| Java agent attached? | `kubectl exec -n apps deploy/petclinic -- env \| grep JAVA_TOOL_OPTIONS` |
| OTel Operator running? | `kubectl get pods -n monitoring \| grep operator` |
| Instrumentation CR exists? | `kubectl get instrumentation -n apps` |
| Agent exporting spans? | `kubectl logs -n monitoring -l app=splunk-otel-collector-agent \| grep -i "sent_spans\|error"` |

### No MySQL metrics

| Check | Command |
|-------|---------|
| mysqld-exporter running? | `kubectl get pods -n apps -l app.kubernetes.io/name=mysql` (should show 2/2) |
| Exporter service exists? | `kubectl get svc mysql-metrics -n apps` |
| Prometheus receiver scraping? | `curl http://localhost:8888/metrics \| grep prometheus` |

### Pods stuck in Pending

```bash
kubectl describe pod <pod-name> -n <namespace>
# Look for: "0/3 nodes are available" or Taints/Tolerations messages
kubectl get nodes --show-labels | grep workload
```

If node labels are missing:
```bash
kubectl label node k8s-roadmap-worker workload=apps
kubectl label node k8s-roadmap-worker2 workload=observability
```

### cert-manager webhook errors

If the OTel Operator pod fails to start with webhook errors, cert-manager may still be initialising. Wait 30 seconds and retry the Helm upgrade.

---

## Appendix C — Glossary

| Term | Definition |
|------|------------|
| **OTel / OpenTelemetry** | Vendor-neutral observability framework for traces, metrics, and logs |
| **OTel Collector** | Standalone agent/gateway that receives, processes, and exports telemetry |
| **OTLP** | OpenTelemetry Protocol — the standard wire format for OTel signals |
| **Auto-instrumentation** | Instrumenting an application without modifying its source code, using a Java agent or similar |
| **DaemonSet** | A Kubernetes workload that runs one pod on every node |
| **Helm** | Kubernetes package manager — installs and upgrades collections of K8s manifests as "charts" |
| **kind** | Kubernetes IN Docker — runs a K8s cluster as Docker containers on your workstation |
| **Realm** | Splunk Observability Cloud regional endpoint identifier (e.g. `us1`, `eu0`) |
| **Instrumentation CR** | Custom resource that tells the OTel Operator how to instrument matching pods |
| **cert-manager** | Kubernetes controller that provisions and renews TLS certificates |
| **mysqld-exporter** | Prometheus exporter that exposes MySQL database metrics on an HTTP endpoint |
| **Trace correlation** | Linking a log record to its originating trace using `trace_id` and `span_id` fields |
| **Service Map** | Splunk APM view that visualises service dependencies inferred from trace data |
