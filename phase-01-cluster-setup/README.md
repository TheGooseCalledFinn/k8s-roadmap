# Phase 1 — Cluster Setup (kind)

Stand up a local multi-node Kubernetes cluster using [kind](https://kind.sigs.k8s.io/) (Kubernetes IN Docker).

## Prerequisites

| Tool | Version | Install |
|------|---------|---------|
| Docker | 24+ | https://docs.docker.com/get-docker/ |
| kind | 0.23+ | `brew install kind` or https://kind.sigs.k8s.io/docs/user/quick-start/#installation |
| kubectl | 1.29+ | `brew install kubectl` or https://kubernetes.io/docs/tasks/tools/ |
| Helm | 3.14+ | `brew install helm` |

Verify:
```bash
docker --version
kind --version
kubectl version --client
helm version
```

## Cluster Configuration

`kind-config.yaml` creates a 3-node cluster:

| Node | Role | Label |
|------|------|-------|
| control-plane | Schedules workloads, runs control plane | — |
| worker-1 | Application workloads | `workload=apps` |
| worker-2 | Observability workloads | `workload=observability` |

Separating workloads onto dedicated nodes mirrors real-world practices and ensures the OTel Collector doesn't compete with app resources.

## Create the Cluster

```bash
kind create cluster --config phase-01-cluster-setup/kind-config.yaml
```

kind automatically updates your kubeconfig. Confirm the active context:

```bash
kubectl config current-context
# expected: kind-k8s-roadmap
```

## Validate

```bash
# All 3 nodes should be Ready
kubectl get nodes -o wide

# Expected output:
# NAME                       STATUS   ROLES           AGE   VERSION
# k8s-roadmap-control-plane  Ready    control-plane   Xm    v1.3x.x
# k8s-roadmap-worker         Ready    <none>          Xm    v1.3x.x
# k8s-roadmap-worker2        Ready    <none>          Xm    v1.3x.x

# Confirm node labels
kubectl get nodes --show-labels | grep workload

# Confirm system pods are running
kubectl get pods -n kube-system
```

## Namespaces

Create the namespaces used throughout this lab:

```bash
kubectl create namespace apps
kubectl create namespace monitoring
```

Verify:
```bash
kubectl get namespaces
```

## Tear Down

```bash
kind delete cluster --name k8s-roadmap
```

---

## Cloud Variant

To replicate this phase on a cloud provider, replace the `kind create cluster` step:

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

All subsequent phases (Helm installs, OTel config, app deploys) are identical after this point.

---

**Next:** [Phase 2 — Deploy Sample Apps](../phase-02-sample-apps/README.md)
