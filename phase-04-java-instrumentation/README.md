# Phase 4 — Java Auto-Instrumentation

Attach the OpenTelemetry Java agent to PetClinic without modifying its source code or Docker image. The OTel Operator handles injection automatically via a pod annotation and an `Instrumentation` custom resource.

## How It Works

```
OTel Operator (watches pods)
    │
    │  sees annotation: inject-java=true
    ▼
Init container injected into PetClinic pod
    │  copies javaagent.jar to shared volume
    ▼
PetClinic JVM starts with:
    JAVA_TOOL_OPTIONS=-javaagent:/otel-auto-instrumentation-java/javaagent.jar
    │
    │  auto-instruments Spring MVC, JDBC, connection pools
    ▼
OTel Agent (DaemonSet, same node) ◀── OTLP traces + metrics + logs
    │
    ▼
Splunk Observability Cloud
```

No code changes. No image rebuilds.

## What Gets Instrumented Automatically

The OTel Java agent instruments Spring Boot apps by bytecode injection at startup:

| Library | Signals Produced |
|---------|-----------------|
| Spring MVC | HTTP server spans (route, method, status) |
| Spring JDBC / Hibernate | DB spans (query, table, `db.system=mysql`) |
| HikariCP | Connection pool metrics |
| JVM | Heap, GC pause, thread count, class loading metrics |
| Logback | Log correlation (trace/span IDs injected into log records) |

## Prerequisites

- Phases 1–3 complete (cluster, apps, and OTel Collector running)
- cert-manager installed (required by the OTel Operator for webhook TLS)

## Step 1 — Install cert-manager

```bash
helm repo add jetstack https://charts.jetstack.io
helm repo update

helm upgrade --install cert-manager jetstack/cert-manager \
  --namespace cert-manager \
  --create-namespace \
  --set crds.enabled=true

kubectl rollout status deployment/cert-manager -n cert-manager
```

## Step 2 — Enable the OTel Operator

The operator is already set to `enabled: true` in `helm/splunk-otel-collector-values.yaml`. Re-run the Helm upgrade to apply it:

```bash
helm upgrade --install splunk-otel-collector \
  splunk-otel-collector-chart/splunk-otel-collector \
  --namespace monitoring \
  --values helm/splunk-otel-collector-values.yaml \
  --values helm/splunk-otel-collector-secret-values.yaml
```

Wait for the operator to become ready:

```bash
kubectl rollout status deployment/splunk-otel-collector-operator -n monitoring
```

Verify the `Instrumentation` CRD is registered:

```bash
kubectl get crd instrumentations.opentelemetry.io
```

## Step 3 — Apply the Instrumentation CR

```bash
kubectl apply -f phase-04-java-instrumentation/k8s/instrumentation.yaml
```

Verify it was created:

```bash
kubectl get instrumentation -n apps
```

## Step 4 — Restart PetClinic

The annotation `instrumentation.opentelemetry.io/inject-java: "true"` is already present in `phase-02-sample-apps/k8s/petclinic-deployment.yaml`. Apply it (or re-apply if already deployed) and restart the pod so the operator can inject the agent:

```bash
kubectl apply -f phase-02-sample-apps/k8s/petclinic-deployment.yaml
kubectl rollout restart deployment/petclinic -n apps
kubectl rollout status deployment/petclinic -n apps
```

## Step 5 — Confirm Agent Injection

After the pod restarts, confirm the init container ran and the agent is attached:

```bash
kubectl describe pod -n apps -l app=petclinic | grep -A5 "Init Containers"
```

You should see an `opentelemetry-auto-instrumentation-java` init container.

Check that `JAVA_TOOL_OPTIONS` is set:

```bash
kubectl exec -n apps deploy/petclinic -- env | grep JAVA_TOOL_OPTIONS
# Expected: JAVA_TOOL_OPTIONS=-javaagent:/otel-auto-instrumentation-java/javaagent.jar
```

Check PetClinic logs for agent startup:

```bash
kubectl logs -n apps -l app=petclinic | grep -i "opentelemetry\|agent"
# Expected: [otel.javaagent] ... OpenTelemetry Java agent X.X.X started
```

## Step 6 — Generate Traffic

Drive requests through PetClinic to produce traces:

```bash
kubectl port-forward svc/petclinic 8080:80 -n apps &

for i in $(seq 1 20); do
  curl -s http://localhost:8080/owners > /dev/null
  curl -s http://localhost:8080/vets.html > /dev/null
  curl -s "http://localhost:8080/owners?lastName=" > /dev/null
  sleep 1
done
```

## Step 7 — Validate in Splunk Observability Cloud

### APM — Traces

1. Navigate to **APM**
2. Select environment: `lab`
3. Service `petclinic` should appear within ~1 minute of the first request
4. Click into a trace — you should see:
   - `GET /owners` HTTP server span
   - Child `SELECT` spans from JDBC with `db.system=mysql`, `db.name=petclinic`
   - Spans attributed with `service.name=petclinic`, `deployment.environment=lab`

### APM — Service Map

Navigate to **APM → Service Map** — you should see `petclinic → mysql` with the DB call dependency drawn automatically from the JDBC spans.

### Infrastructure — JVM Metrics

Navigate to **Infrastructure → My Data Center → JVM** — you should see:
- `jvm.memory.used`
- `jvm.gc.duration`
- `jvm.threads.count`

### Log Observer — Correlated Logs

1. Navigate to **Log Observer**
2. Filter by `service.name = petclinic`
3. Click a log line — if it carries a `trace_id`, you can click **View Trace** to jump directly to the correlated trace in APM

---

## Troubleshooting

**Init container not injected**

Confirm the operator is running and the namespace has the required label:
```bash
kubectl get namespace apps --show-labels
```
Some operator versions require the namespace to be labelled:
```bash
kubectl label namespace apps opentelemetry.io/instrumentation=enabled
```

**Traces not appearing in Splunk**

Check the OTLP receiver is reachable from the pod:
```bash
kubectl exec -n apps deploy/petclinic -- curl -v http://${SPLUNK_OTEL_AGENT}:4317 2>&1 | head -10
```

Check the agent is exporting:
```bash
kubectl logs -n monitoring -l app=splunk-otel-collector-agent | grep -i "traces\|export\|error"
```

**`SPLUNK_OTEL_AGENT` env var is empty**

This env var is injected by the operator via the K8s downward API. If it's missing, the operator may not have processed the pod. Confirm the `Instrumentation` CR is in the same namespace as the pod (`apps`):
```bash
kubectl get instrumentation -n apps
```

---

**Next:** [Phase 5 — Validate End-to-End](../phase-05-validation/README.md)
