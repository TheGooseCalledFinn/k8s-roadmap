# Phase 3 — Deploy OTel Collector

Deploy the Splunk distribution of the OpenTelemetry Collector into the `monitoring` namespace using Helm. This is the central telemetry pipeline for the lab.

## What Gets Deployed

| Component | Kind | Node | Collects |
|-----------|------|------|----------|
| Agent | DaemonSet (1 pod/node) | All nodes | Container logs, host metrics, OTLP from apps, MySQL metrics |
| Cluster Receiver | Deployment (1 pod) | `workload=observability` | K8s API metrics (node/pod status, resource counts, events) |

```
PetClinic ──OTLP──▶ Agent (on apps node) ──▶ Splunk Observability Cloud
MySQL ──Prometheus─▶ Agent (scrape)       ──▶ Splunk Infrastructure
All pods ──logs────▶ Agent (node fs)      ──▶ Splunk Log Observer
K8s API ───────────▶ Cluster Receiver     ──▶ Splunk Infrastructure
```

## Prerequisites

- Phases 1 and 2 complete (cluster running, PetClinic + MySQL deployed)
- Splunk Observability Cloud access token and realm

## Step 1 — Add the Helm Repo

```bash
helm repo add splunk-otel-collector-chart https://signalfx.github.io/splunk-otel-collector-chart
helm repo update
```

## Step 2 — Create Your Secret Values File

```bash
cp helm/splunk-otel-collector-secret-values.yaml.template \
   helm/splunk-otel-collector-secret-values.yaml
```

Edit `helm/splunk-otel-collector-secret-values.yaml` and fill in your realm and access token. This file is gitignored and will not be committed.

## Step 3 — Install the Collector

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

## Step 4 — Validate Locally

### Pods are running

```bash
kubectl get pods -n monitoring

# Expected (one agent pod per node = 3 total):
# NAME                                                    READY   STATUS
# splunk-otel-collector-agent-xxxxx                       1/1     Running   (control-plane)
# splunk-otel-collector-agent-xxxxx                       1/1     Running   (worker - apps)
# splunk-otel-collector-agent-xxxxx                       1/1     Running   (worker - observability)
# splunk-otel-collector-k8s-cluster-receiver-xxxxxxxxx    1/1     Running
```

### Collector logs show no errors

```bash
# Agent logs
kubectl logs -n monitoring -l app=splunk-otel-collector-agent --tail=50

# Cluster receiver logs
kubectl logs -n monitoring -l app=splunk-otel-collector-k8s-cluster-receiver --tail=50
```

Look for: `Everything is ready.` and no `ERROR` lines.

### MySQL metrics are being scraped

```bash
kubectl logs -n monitoring -l app=splunk-otel-collector-agent \
  | grep -i "mysql\|prometheus"
```

You should see successful scrape logs for the `mysql-exporter` job.

## Step 5 — Validate in Splunk Observability Cloud

### Infrastructure (K8s + host metrics)

1. Navigate to **Infrastructure → Kubernetes**
2. Your cluster `k8s-roadmap` should appear within ~2 minutes
3. Drill into nodes and pods — CPU, memory, and network metrics should be populated

### Log Observer (container logs)

1. Navigate to **Log Observer**
2. Filter by `k8s.cluster.name = k8s-roadmap`
3. You should see logs from all running pods (petclinic, mysql, otel-collector)

### MySQL metrics

1. Navigate to **Metrics → Metric Finder**
2. Search for `mysql_` — you should see metrics like:
   - `mysql_global_status_queries`
   - `mysql_global_status_connections`
   - `mysql_info_schema_innodb_metrics_row_operations_row_reads_total`

> **Note:** Traces from PetClinic will NOT appear yet — that requires the Java OTel agent added in Phase 4.

## Troubleshooting

**Agent pods are Pending**

Check that the `apps` and `observability` node labels exist:
```bash
kubectl get nodes --show-labels | grep workload
```
Re-apply labels if missing:
```bash
kubectl label node k8s-roadmap-worker workload=apps
kubectl label node k8s-roadmap-worker2 workload=observability
```

**No data in Splunk after 5 minutes**

Verify the realm and token are correct:
```bash
kubectl get secret splunk-otel-collector -n monitoring -o jsonpath='{.data.splunk_observability_access_token}' | base64 -d
```

Check for export errors in agent logs:
```bash
kubectl logs -n monitoring -l app=splunk-otel-collector-agent | grep -i "error\|failed\|unauthorized"
```

**MySQL metrics not appearing**

Verify the mysqld-exporter service exists:
```bash
kubectl get svc mysql-metrics -n apps
```
If it's missing, confirm `metrics.enabled: true` is set in `helm/mysql-values.yaml` and re-run the MySQL helm upgrade.

---

## Upgrading the Collector Config

Any time you change `splunk-otel-collector-values.yaml`, re-run the install command from Step 3. Helm will perform a rolling update of the DaemonSet and Deployment.

---

**Next:** [Phase 4 — Java Auto-Instrumentation](../phase-04-java-instrumentation/README.md)
