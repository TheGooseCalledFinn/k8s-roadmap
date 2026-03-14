# Phase 5 — End-to-End Validation

Confirm that all three telemetry signals (traces, metrics, logs) are flowing correctly from PetClinic and MySQL through the OTel Collector into Splunk Observability Cloud.

## Validation Checklist

Use this as your completion checklist. Each row maps to a step below.

| # | Signal | Source | Splunk Destination | Expected |
|---|--------|--------|--------------------|----------|
| 1 | Traces | PetClinic (Java agent) | APM → Service Map | `petclinic` service, `petclinic→mysql` dependency |
| 2 | Traces | PetClinic JDBC spans | APM → Trace Detail | `db.system=mysql`, `db.name=petclinic` attributes |
| 3 | JVM Metrics | Java agent | Infrastructure → JVM | `jvm.memory.used`, `jvm.gc.duration` |
| 4 | MySQL Metrics | mysqld-exporter | Infrastructure → Metrics | `mysql_global_status_queries` |
| 5 | K8s Metrics | Cluster Receiver | Infrastructure → Kubernetes | `k8s-roadmap` cluster, node/pod health |
| 6 | Container Logs | OTel Agent | Log Observer | Logs from `petclinic`, `mysql` pods |
| 7 | Log Correlation | Java agent + Logback | Log Observer → APM | `trace_id` present on log lines |
| 8 | Error Spans | `/oups` endpoint | APM → Errors | 500 error spans with stack trace |

---

## Step 1 — Pre-flight: Confirm All Pods Are Running

```bash
# Everything should be Running with no restarts
kubectl get pods -n apps
kubectl get pods -n monitoring
kubectl get pods -n cert-manager

# OTel Collector agent — one pod per node (expect 3)
kubectl get pods -n monitoring -l app=splunk-otel-collector-agent
```

If any pod is not `Running`, revisit the relevant phase before continuing.

---

## Step 2 — Generate Traffic

Open two terminals.

**Terminal 1 — port-forward:**
```bash
kubectl port-forward svc/petclinic 8080:80 -n apps
```

**Terminal 2 — traffic script:**
```bash
chmod +x phase-05-validation/scripts/generate-traffic.sh
./phase-05-validation/scripts/generate-traffic.sh 30
```

The script hits 5 endpoints per iteration including `/oups` (intentional 500) to produce error spans. Let it complete all 30 rounds.

---

## Step 3 — Validate Traces in Splunk APM

Allow ~60 seconds after traffic generation for traces to appear.

### Service Map
**APM → Service Map**, environment: `lab`

- [ ] `petclinic` node is visible
- [ ] Arrow from `petclinic` → `mysql` (drawn from JDBC spans automatically)
- [ ] Latency and request rate shown on the `petclinic` node

### Trace Detail
**APM → Traces**, filter `service.name = petclinic`

Click into any trace for `GET /owners` and verify:

- [ ] Root span: `GET /owners` (Spring MVC)
- [ ] Child span(s): `SELECT` statements with:
  - `db.system = mysql`
  - `db.name = petclinic`
  - `db.statement` populated (the actual SQL)
- [ ] Resource attributes present: `deployment.environment=lab`, `service.version=3.3.0`

### Error Traces
Filter `sf_error = true`

- [ ] Traces from `GET /oups` appear with HTTP status 500
- [ ] Exception details / stack trace visible in span events

---

## Step 4 — Validate Metrics in Splunk Infrastructure

### Kubernetes Cluster
**Infrastructure → Kubernetes Navigator**

- [ ] Cluster `k8s-roadmap` appears
- [ ] 3 nodes shown (control-plane + 2 workers)
- [ ] Pod `petclinic` and `mysql-0` visible under the `apps` namespace
- [ ] CPU and memory usage populated for each pod

### JVM Metrics
**Infrastructure → My Data Center → JVM** (or Metrics → Metric Finder)

Search for `jvm.`:

- [ ] `jvm.memory.used` — heap usage over time
- [ ] `jvm.gc.duration` — GC pause durations
- [ ] `jvm.threads.count` — live thread count
- [ ] All metrics tagged with `service.name=petclinic`

### MySQL Metrics
**Metrics → Metric Finder**, search `mysql_`

- [ ] `mysql_global_status_queries` — query throughput
- [ ] `mysql_global_status_connections` — connection count
- [ ] `mysql_global_status_innodb_row_ops_read_total` — InnoDB reads

---

## Step 5 — Validate Logs in Splunk Log Observer

**Log Observer**, filter: `k8s.cluster.name = k8s-roadmap`

- [ ] Log lines from `petclinic` pod visible
- [ ] Log lines from `mysql-0` pod visible
- [ ] Log lines from OTel Collector agent pods visible

### Log–Trace Correlation
Filter to `service.name = petclinic` and find a log line that occurred during a request:

- [ ] `trace_id` field present on the log line (injected by Logback + OTel agent)
- [ ] Clicking **View Trace** (or using the `trace_id` value in APM) jumps to the correlated trace

---

## Step 6 — Spot Check: OTel Collector Internal Metrics

The Collector exposes its own health metrics — useful for confirming export success rates.

```bash
# Port-forward the agent's internal metrics port
kubectl port-forward -n monitoring \
  $(kubectl get pod -n monitoring -l app=splunk-otel-collector-agent -o name | head -1) \
  8888:8888

# In another terminal:
curl -s http://localhost:8888/metrics | grep -E "otelcol_exporter_sent|otelcol_receiver_accepted"
```

Key metrics to check:

| Metric | Meaning |
|--------|---------|
| `otelcol_exporter_sent_spans` | Traces successfully exported to Splunk |
| `otelcol_exporter_sent_metric_points` | Metrics successfully exported |
| `otelcol_exporter_sent_log_records` | Logs successfully exported |
| `otelcol_exporter_send_failed_spans` | Export failures — should be 0 |
| `otelcol_receiver_accepted_spans` | Spans received from the Java agent |

---

## Summary

If all checklist items above are ticked, the lab is complete:

```
✅ PetClinic → Java OTel Agent → OTel Collector Agent → Splunk APM (traces)
✅ MySQL → mysqld-exporter → OTel Collector Agent → Splunk Infrastructure (metrics)
✅ K8s API → Cluster Receiver → Splunk Infrastructure (cluster/node/pod metrics)
✅ All pods → OTel Collector Agent → Splunk Log Observer (logs, with trace correlation)
```

---

## Troubleshooting Decision Tree

**No traces in APM**
1. Is the Java agent attached? → `kubectl exec -n apps deploy/petclinic -- env | grep JAVA_TOOL_OPTIONS`
2. Is the agent exporting? → `kubectl logs -n monitoring -l app=splunk-otel-collector-agent | grep -i "error\|export"`
3. Is the OTLP port open on the agent? → `kubectl get svc -n monitoring | grep agent`

**No metrics from MySQL**
1. Is mysqld-exporter running? → `kubectl get pods -n apps -l app.kubernetes.io/name=mysql`
2. Is the service reachable? → `kubectl get svc mysql-metrics -n apps`
3. Is the Prometheus receiver scraping? → `curl http://localhost:8888/metrics | grep prometheus`

**Logs missing `trace_id`**
1. Is log export enabled in the Instrumentation CR? → `kubectl get instrumentation -n apps -o yaml | grep LOGS`
2. Did PetClinic restart after the Instrumentation CR was applied? → `kubectl rollout restart deployment/petclinic -n apps`

---

**Lab complete.** See the repo root README for the Confluence guide outline (stretch goal).
