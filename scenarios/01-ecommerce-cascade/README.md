# Scenario 1: The Slow Checkout - E-Commerce Latency Cascade

## Overview

This scenario demonstrates a **cascading failure pattern** where a subtle configuration change in one resource causes a chain reaction of performance degradation across multiple services.

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                                                                             │
│   ┌──────────────┐      ┌──────────────┐      ┌──────────────────────────┐ │
│   │              │      │              │      │                          │ │
│   │   Users      │─────▶│  Container   │─────▶│  Container App           │ │
│   │   (Load)     │      │  App (Web)   │      │  (API)                   │ │
│   │              │      │              │      │                          │ │
│   └──────────────┘      └──────────────┘      └────────────┬─────────────┘ │
│                                                            │               │
│                              ┌─────────────────────────────┼───────────┐   │
│                              │                             │           │   │
│                              ▼                             ▼           │   │
│                    ┌──────────────────┐      ┌──────────────────────┐  │   │
│                    │                  │      │                      │  │   │
│                    │  Azure Cache     │      │    CosmosDB          │  │   │
│                    │  for Redis       │      │    (Products/Orders) │  │   │
│                    │  (Session/Cart)  │      │                      │  │   │
│                    │                  │      │                      │  │   │
│                    └──────────────────┘      └──────────────────────┘  │   │
│                                                                        │   │
│   ┌──────────────────────────────────────────────────────────────────────┐ │
│   │  Monitoring: Log Analytics + Application Insights + Diagnostic Logs  │ │
│   └──────────────────────────────────────────────────────────────────────┘ │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

## The Failure Scenario

### Visible Symptom
- Checkout requests are timing out
- Users report slow cart operations
- High latency across the board

### What Actually Happens (The Cascade)

1. **break.ps1** reduces CosmosDB RU/s from 4000 to 400 (simulating "cost optimization")
2. CosmosDB starts throttling requests (HTTP 429)
3. API retries CosmosDB calls (exponential backoff = more latency)
4. API response times spike dramatically
5. Redis connections are held longer (waiting for API)
6. Redis connection pool becomes exhausted
7. Frontend times out waiting for API

### Why This Is Hard to Debug Manually

- Redis metrics show connection issues → looks like Redis is the problem!
- API latency is high → looks like API has a bug!
- CosmosDB 429s are buried in diagnostic logs
- Need to correlate:
  - CosmosDB RU consumption and 429 errors
  - API dependency latency
  - Redis connection pool metrics
  - Activity Log (RU scaling event)

## How Deep Investigation Solves This

The SRE Agent will:

1. **Initial Investigation**
   - Check frontend latency metrics (high)
   - Check API latency metrics (high, dependency on CosmosDB)
   - Notice Redis connection warnings

2. **Hypothesis Generation**
   - Hypothesis 1: "Redis is overloaded" → Will be invalidated (Redis CPU/Memory normal)
   - Hypothesis 2: "API has performance bug" → Will be invalidated (no code changes)
   - Hypothesis 3: "Downstream dependency throttling" → Will be validated

3. **Hypothesis Validation**
   - For Hypothesis 3, queries CosmosDB metrics
   - **Finds HTTP 429 (Too Many Requests) spike**
   - Checks Activity Log
   - **Finds RU/s was reduced** at time T
   - Correlates: latency started exactly after RU reduction

4. **Conclusion**
   - Root Cause: CosmosDB RU throttling due to reduced provisioned throughput
   - Recommendation: Increase RU/s or enable autoscale

## Setup Instructions

### Prerequisites

- **Azure CLI** installed and logged in (`az login`)
- **PowerShell 7+** (`winget install Microsoft.PowerShell`)
- Contributor access to your Azure subscription
- Quota for Container Apps (2 cores) and Azure Cache for Redis

### Deploy

```powershell
cd scenarios/01-ecommerce-cascade/scripts
pwsh ./deploy.ps1
```

This deploys:
- Container Apps Environment with 2 apps (Web, API)
- Azure Container Registry (for custom images)
- Azure Cache for Redis (Basic tier)
- CosmosDB account with database and container (Entra ID auth)
- Log Analytics Workspace + Application Insights
- All diagnostic settings enabled

**Deployment takes approximately 20-25 minutes** (Redis Cache alone takes ~15 minutes).

### Test Healthy State

```powershell
# Generate load
./scripts/generate-load.ps1

# Check status
./scripts/status.ps1
```

### Break It

```powershell
./scripts/break.ps1
```

This reduces CosmosDB RU/s from 4000 to 400.

### Trigger Investigation

Generate load while the system is broken:

```powershell
./scripts/generate-load.ps1
Start-Sleep -Seconds 120
./scripts/status.ps1  # Should show high latency and errors
```

Now use SRE Agent:
> "Our checkout is very slow and timing out. What's causing the latency?"

### Fix It

```powershell
./scripts/fix.ps1
```

This restores CosmosDB RU/s to 4000.

### Teardown

```powershell
./scripts/teardown.ps1
```

## Expected Investigation Findings

| Phase | Finding |
|-------|---------|
| Initial | High request latency across Web and API |
| Initial | API shows high dependency duration to CosmosDB |
| Initial | Redis connection pool warnings |
| Hypothesis | "Downstream throttling" hypothesis generated |
| Validation | CosmosDB metrics show 429 errors |
| Validation | CosmosDB RU consumption at 100% |
| Validation | Activity Log shows RU/s scaling event |
| Conclusion | Root cause: CosmosDB throttling due to reduced RU/s |

## Files

```
01-ecommerce-cascade/
├── README.md                    # This file
├── config.json                  # Generated by deploy.ps1 (not in git)
├── infra/
│   ├── main.bicep              # Main deployment template
│   └── modules/
│       ├── acr.bicep           # Azure Container Registry
│       ├── container-apps.bicep # Container Apps Environment + Apps
│       ├── cosmosdb.bicep      # CosmosDB account + database
│       ├── cosmosdb-rbac.bicep # CosmosDB role assignment for managed identity
│       ├── monitoring.bicep    # Log Analytics + App Insights
│       └── redis.bicep         # Azure Cache for Redis
├── apps/
│   ├── api/                    # API Container App
│   │   ├── Dockerfile
│   │   ├── package.json
│   │   └── server.js           # Express API with CosmosDB + Redis
│   └── web/                    # Frontend Container App
│       ├── Dockerfile
│       ├── package.json
│       └── server.js           # Express frontend with UI
└── scripts/
    ├── deploy.ps1              # Full deployment (infra + Docker build + config)
    ├── break.ps1               # Reduce CosmosDB RU/s to 400
    ├── fix.ps1                 # Restore CosmosDB RU/s to 4000
    ├── status.ps1              # Check health and metrics
    ├── generate-load.ps1       # Generate traffic
    └── teardown.ps1            # Delete all resources
```
