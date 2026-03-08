# ShopFlow DevOps Platform

> End-to-end DevOps platform for a microservices e-commerce system.  
> Covers: Local Dev → CI/CD → IaC → Kubernetes → GitOps → Monitoring → Autoscaling → Secrets Management.

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────┐
│                        Developer                            │
│                git push / PR                                │
└──────────────────────┬──────────────────────────────────────┘
                       │
                       ▼
┌─────────────────────────────────────────────────────────────┐
│                    GitHub                                   │
│              (source of truth)                              │
└──────────┬────────────────────────────┬─────────────────────┘
           │ triggers                   │ manifest update
           ▼                            ▼
┌──────────────────────┐   ┌────────────────────────────────┐
│   GitHub Actions      │   │         ArgoCD                 │
│   CI Pipeline         │   │   (GitOps controller)          │
│                       │   │                                │
│  1. lint              │   │  Watches helm/ directory       │
│  2. test              │   │  Detects manifest changes      │
│  3. docker build      │   │  Syncs to Kubernetes           │
│  4. trivy scan        │   │                                │
│  5. push to GHCR      │   └───────────────┬────────────────┘
│  6. update manifests  │                   │ deploys
└──────────┬────────────┘                   ▼
           │ push image         ┌───────────────────────────┐
           ▼                    │      Kubernetes (EKS)      │
┌──────────────────────┐        │                           │
│  Container Registry   │        │  namespace: shopflow-prod │
│  (GHCR)               │        │                           │
│                       │        │  ┌────────┐ ┌──────────┐  │
│  shopflow-frontend    │        │  │frontend│ │ backend  │  │
│  shopflow-backend     │        │  │ 2 pods │ │ 2-10 pods│  │
│  shopflow-worker      │        │  └────────┘ └──────────┘  │
│                       │        │             ┌──────────┐  │
└───────────────────────┘        │             │  worker  │  │
                                 │             │ 1-8 pods │  │
                                 │             └──────────┘  │
                                 │                           │
                                 │  Infrastructure:          │
                                 │  PostgreSQL  Redis  MQ    │
                                 └──────────────┬────────────┘
                                                │
                                                ▼
                                 ┌─────────────────────────────┐
                                 │        Monitoring            │
                                 │                             │
                                 │  Prometheus  →  Grafana     │
                                 │  Loki (logs)                │
                                 │  Alertmanager               │
                                 └─────────────────────────────┘
```

## CI/CD Pipeline Flow

```
git push
    │
    ├─► lint (ESLint)
    │
    ├─► test (Jest + real Postgres/Redis)
    │         └── coverage report → Codecov
    │
    ├─► docker build (multi-stage, layer cache)
    │         └── tags: sha-<commit>, branch-name, latest(main only)
    │
    ├─► trivy security scan
    │         └── fails on CRITICAL/HIGH CVEs
    │
    ├─► push → ghcr.io/your-org/shopflow-{service}:sha-<commit>
    │
    └─► update helm/*/values.yaml  →  git push [skip ci]
              │
              └─► ArgoCD detects change → deploys to cluster
```

## Infrastructure (Terraform)

```
AWS Region: us-east-1
│
├── VPC (10.0.0.0/16)
│   ├── Public Subnets  (2 AZs)  ← ALB, NAT GW
│   └── Private Subnets (2 AZs)  ← EKS nodes
│
├── EKS Cluster (v1.29)
│   └── Node Group: t3.medium  (min:1, desired:2, max:5)
│       └── Cluster Autoscaler watches this
│
├── Security Groups
│   ├── ALB: 80/443 inbound from 0.0.0.0/0
│   └── Nodes: NodePort range from ALB only
│
└── OIDC Provider (for IRSA – pod-level IAM roles)
```

## Local Development

**Prerequisites:** Docker, Docker Compose

```bash
# 1. Clone and setup
git clone https://github.com/your-org/shopflow
cd shopflow
./scripts/setup-local.sh

# 2. Or manually:
cp .env.example .env
docker compose up --build

# 3. With monitoring:
docker compose --profile monitoring up
```

**Service URLs:**

| Service        | URL                         |
|---------------|------------------------------|
| Frontend      | http://localhost             |
| Backend API   | http://localhost:3000        |
| RabbitMQ UI   | http://localhost:15672       |
| Grafana       | http://localhost:3001        |
| Prometheus    | http://localhost:9090        |

---

## Kubernetes Deployment

```bash
# Bootstrap cluster (one-time)
cd terraform && terraform apply

# Install ArgoCD
kubectl create namespace argocd
helm repo add argo https://argoproj.github.io/argo-helm
helm install argocd argo/argo-cd -n argocd

# Deploy ArgoCD applications (GitOps takes over from here)
kubectl apply -f k8s/argocd/applications.yaml

# Install monitoring
helm repo add grafana https://grafana.github.io/helm-charts
helm install loki grafana/loki-stack -f logging/loki-stack-values.yaml -n monitoring
```

After this, every `git push` automatically deploys via ArgoCD.

---

## Autoscaling

Horizontal Pod Autoscalers are configured for all services:

| Service  | Min | Max | CPU trigger | Memory trigger |
|----------|-----|-----|-------------|----------------|
| backend  | 2   | 10  | 70%         | 80%            |
| frontend | 2   | 6   | 70%         | –              |
| worker   | 1   | 8   | 60%         | –              |

Scale-down has a 5-minute stabilization window to avoid flapping.

---

## Secrets Management

Secrets flow: **AWS Secrets Manager → External Secrets Operator → Kubernetes Secrets**

```
AWS Secrets Manager
      │
      │  (refreshed every 1h by ESO)
      ▼
ExternalSecret (k8s CRD)
      │
      ▼
Kubernetes Secret  ──►  Pod env vars
```

**Never store secrets in Git.** See `.gitignore` and `.env.example`.

To rotate leaked credentials:
```bash
./scripts/rotate-secrets.sh --all
```

---

## Troubleshooting

### Problem 1 – Deployment fails: image not found
```bash
# Diagnose
./scripts/debug-deployment.sh backend sha-abc1234

# Root cause: using :latest tag (mutable) instead of sha-<commit>
# Fix: CI pipeline always tags images as sha-<git-sha>
# Helm values are auto-updated by the CI pipeline's last step
```

### Problem 2 – Backend crashes under load
```bash
# Check HPA status
kubectl get hpa -n shopflow-prod

# Check if HPA is at max replicas (alert fires automatically)
kubectl describe hpa shopflow-backend -n shopflow-prod

# Immediate relief: manually scale
kubectl scale deployment shopflow-backend --replicas=6 -n shopflow-prod

# Long-term: adjust HPA maxReplicas in helm/backend/values.yaml
```

### Problem 3 – No visibility / silent errors
```
Grafana dashboard: http://grafana.shopflow.example.com
  → Dashboard: "ShopFlow – Service Overview"
  → Shows: request rate, error %, p95 latency, CPU, memory, HPA replicas

Alerts fire to Slack when:
  - 5xx error rate > 5%
  - p95 latency > 1s
  - CPU > 80% for 10 min
  - HPA at max replicas
```

### Problem 4 – Secrets leaked to Git
```bash
# 1. Rotate immediately
./scripts/rotate-secrets.sh --all

# 2. Purge from history
git filter-branch --force --tree-filter 'rm -f path/to/secret.yaml' HEAD
git push origin --force --all

# 3. Install pre-commit guard
pip install detect-secrets
detect-secrets scan > .secrets.baseline
# Add to .pre-commit-config.yaml

# 4. Move to External Secrets Operator (already configured in k8s/base/secrets.yaml)
```

---

## Tech Stack

| Layer              | Technology                         |
|--------------------|------------------------------------|
| Frontend           | React 18 + Nginx                   |
| Backend API        | Node.js + Express                  |
| Worker             | Node.js + amqplib                  |
| Database           | PostgreSQL 16                      |
| Cache              | Redis 7                            |
| Message Queue      | RabbitMQ 3.12                      |
| Containers         | Docker + Docker Compose (local)    |
| Orchestration      | Kubernetes (Amazon EKS)            |
| Package Manager    | Helm 3                             |
| IaC                | Terraform 1.6+                     |
| CI/CD              | GitHub Actions                     |
| GitOps             | ArgoCD                             |
| Monitoring         | Prometheus + Grafana               |
| Logging            | Grafana Loki + Promtail            |
| Secrets            | AWS Secrets Manager + ESO          |
| Registry           | GitHub Container Registry (GHCR)   |
| Cloud              | AWS (EKS, VPC, IAM, Secrets Mgr)   |

---

## Project Structure

```
shopflow/
├── app/
│   ├── frontend/          # React + Nginx
│   │   ├── src/
│   │   ├── nginx.conf
│   │   └── Dockerfile
│   ├── backend/           # Node.js REST API
│   │   ├── src/server.js
│   │   └── Dockerfile
│   └── worker/            # RabbitMQ consumer
│       ├── src/worker.js
│       └── Dockerfile
├── docker/
│   └── postgres/init.sql  # DB schema + seed data
├── helm/
│   ├── frontend/          # Helm chart
│   ├── backend/           # Helm chart + HPA
│   └── worker/            # Helm chart
├── terraform/
│   ├── main.tf            # Root module
│   ├── vpc/               # VPC, subnets, NAT GW
│   ├── eks/               # EKS cluster + node groups
│   └── security/          # Security groups
├── k8s/
│   ├── argocd/            # ArgoCD Application manifests
│   └── base/              # Secrets (ESO), ConfigMaps
├── monitoring/
│   ├── prometheus/        # Scrape config + alert rules
│   └── grafana/           # Dashboard JSON
├── logging/
│   └── loki-stack-values.yaml
├── scripts/
│   ├── setup-local.sh     # Bootstrap local dev
│   ├── debug-deployment.sh # Problem 1 debugger
│   └── rotate-secrets.sh  # Problem 4 remediation
├── .github/workflows/ci.yml
├── docker-compose.yml
├── .env.example
└── README.md
```
