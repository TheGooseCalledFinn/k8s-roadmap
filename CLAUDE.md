# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

A hands-on Kubernetes + OpenTelemetry learning lab for a Solutions Architect. The goal is to deploy sample applications (Java, MySQL) onto a Kubernetes cluster, instrument them with OpenTelemetry, and validate end-to-end telemetry flow into Splunk Observability Cloud.

## Intended Architecture

```
Sample Apps (Java + MySQL)
        │
        ▼
OTel SDK (auto-instrumentation)
        │  traces / metrics / logs
        ▼
OTel Collector (deployed via Helm, runs in-cluster)
        │
        ▼
Splunk Observability Cloud
```

## Tech Stack

- **Kubernetes**: kind or minikube locally; EKS/GKE/AKS as cloud options (TBD)
- **Helm**: primary deployment mechanism for OTel Collector and sample apps
- **OpenTelemetry**: OTel Collector + Java auto-instrumentation agent
- **MySQL**: instrumented via OTel Collector receiver (not in-app SDK)
- **Splunk Observability Cloud**: target backend for traces, metrics, and logs

## Repository Conventions

- All Helm values files live under `/helm/` and are versioned
- Each lab phase has its own subdirectory with a `README.md` explaining setup and validation steps
- Prefer Helm over raw Kubernetes YAML wherever possible
- Use [OTel semantic conventions](https://opentelemetry.io/docs/specs/semconv/) for all attribute names (e.g. `db.system`, `service.name`, `http.route`)

## Intended Directory Layout

```
/helm/                  # Helm values files (one per chart/deployment)
/apps/                  # Sample application source (Java, etc.)
/k8s/                   # Raw manifests only when Helm is not applicable
/docs/ or per-phase README.md files  # Phase-by-phase lab guides
```

## Key Phases (Lab Roadmap)

1. Cluster setup (kind/minikube or cloud provider)
2. Deploy sample Java app + MySQL
3. Deploy OTel Collector via Helm with Splunk exporter configured
4. Attach Java auto-instrumentation agent (OTel Java agent JAR or Operator)
5. Validate traces → Splunk APM, metrics → Splunk Infrastructure, logs → Splunk Log Observer

## Splunk OTel Helm Chart

The primary Helm chart for this lab is `splunk-otel-collector` from the Splunk chart repo:

```bash
helm repo add splunk-otel-collector-chart https://signalfx.github.io/splunk-otel-collector-chart
helm repo update
```

Values files for this chart live at `helm/splunk-otel-collector-values.yaml`.

## Common kubectl / Helm Commands

```bash
# Check cluster
kubectl cluster-info
kubectl get nodes

# Deploy/upgrade OTel Collector
helm upgrade --install splunk-otel-collector splunk-otel-collector-chart/splunk-otel-collector \
  -f helm/splunk-otel-collector-values.yaml \
  --namespace monitoring --create-namespace

# Tail OTel Collector logs
kubectl logs -n monitoring -l app=splunk-otel-collector -f

# Verify Java app pods
kubectl get pods -n <app-namespace>
kubectl describe pod <pod-name> -n <app-namespace>
```
