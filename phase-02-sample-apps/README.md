# Phase 2 — Deploy Sample Applications

Deploy the Spring PetClinic Java application and a MySQL database into the `apps` namespace. These are the workloads that will be instrumented in Phase 3.

## What Gets Deployed

| Workload | Image | Namespace | Node |
|----------|-------|-----------|------|
| Spring PetClinic | `ghcr.io/spring-petclinic/spring-petclinic:3.3.0` | `apps` | `workload=apps` |
| MySQL 8.x | Bitnami Helm chart | `apps` | `workload=apps` |

PetClinic is a standard Spring Boot + Spring Data JPA application. With the `mysql` profile active it connects to MySQL over JDBC and initialises its own schema on first boot.

## Prerequisites

- Phase 1 complete: cluster running, `apps` and `monitoring` namespaces exist
- Bitnami Helm repo added:

```bash
helm repo add bitnami https://charts.bitnami.com/bitnami
helm repo update
```

## Step 1 — Deploy MySQL

```bash
helm upgrade --install mysql bitnami/mysql \
  --namespace apps \
  --values helm/mysql-values.yaml
```

Wait for MySQL to become ready (~60–90s on kind):

```bash
kubectl rollout status statefulset/mysql -n apps
```

Verify the secret was created by the chart (PetClinic will reference it):

```bash
kubectl get secret mysql -n apps
```

## Step 2 — Deploy PetClinic

```bash
kubectl apply -f phase-02-sample-apps/k8s/petclinic-deployment.yaml
kubectl apply -f phase-02-sample-apps/k8s/petclinic-service.yaml
```

PetClinic starts slowly on first run — it runs Flyway/DDL migrations against MySQL before accepting traffic. The readiness probe gives it up to 120s.

Watch the rollout:

```bash
kubectl rollout status deployment/petclinic -n apps
```

Stream logs while it initialises:

```bash
kubectl logs -n apps -l app=petclinic -f
```

Look for: `Started PetClinicApplication in X seconds`

## Step 3 — Validate

```bash
# Both pods should be Running and Ready
kubectl get pods -n apps

# Expected:
# NAME                         READY   STATUS    RESTARTS
# mysql-0                      2/2     Running   0          <- 2/2 because mysqld-exporter sidecar
# petclinic-xxxxxxxxx-xxxxx    1/1     Running   0
```

Check PetClinic can reach MySQL by inspecting its logs:

```bash
kubectl logs -n apps -l app=petclinic | grep -i "started\|error\|mysql"
```

## Step 4 — Access the Application

kind doesn't provision LoadBalancers, so use `port-forward`:

```bash
kubectl port-forward svc/petclinic 8080:80 -n apps
```

Open http://localhost:8080 in your browser. You should see the PetClinic home page.

## Step 5 — Generate Traffic

Drive some HTTP traffic to produce interesting traces in Phase 3:

```bash
# While port-forward is running in another terminal:

# List owners
curl http://localhost:8080/owners

# View vets
curl http://localhost:8080/vets.html

# Simple load loop (30 requests)
for i in $(seq 1 30); do
  curl -s http://localhost:8080/owners > /dev/null
  curl -s http://localhost:8080/vets.html > /dev/null
  sleep 1
done
```

## MySQL Metrics Endpoint

The Bitnami chart deployed a `mysqld-exporter` sidecar on the MySQL pod. Verify it's exposing metrics (the OTel Collector will scrape this in Phase 3):

```bash
# Forward the exporter port
kubectl port-forward svc/mysql-metrics 9104:9104 -n apps

# In another terminal
curl http://localhost:9104/metrics | head -30
```

You should see Prometheus-formatted MySQL metrics (`mysql_global_status_*`, `mysql_info_schema_*`, etc.).

---

## Tear Down (if needed)

```bash
kubectl delete -f phase-02-sample-apps/k8s/
helm uninstall mysql -n apps
```

---

**Next:** [Phase 3 — Deploy OTel Collector](../phase-03-otel-collector/README.md)
