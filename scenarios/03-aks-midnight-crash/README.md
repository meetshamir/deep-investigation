# Scenario 3: The Midnight Crash - AKS Resource Starvation

## Overview

This scenario demonstrates a **temporal pattern failure** where a scheduled workload causes resource starvation, leading to intermittent crashes that only happen at specific times.

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              AKS Cluster                                    │
│  ┌────────────────────────────────────────────────────────────────────────┐ │
│  │  Namespace: production                                                  │ │
│  │  ┌──────────────────┐  ┌──────────────────┐  ┌──────────────────┐     │ │
│  │  │  web-api         │  │  worker          │  │  redis           │     │ │
│  │  │  (3 replicas)    │  │  (2 replicas)    │  │  (1 replica)     │     │ │
│  │  │  Priority: Low   │  │  Priority: Med   │  │  Priority: High  │     │ │
│  │  └──────────────────┘  └──────────────────┘  └──────────────────┘     │ │
│  └────────────────────────────────────────────────────────────────────────┘ │
│                                                                             │
│  ┌────────────────────────────────────────────────────────────────────────┐ │
│  │  Namespace: batch-jobs                                                  │ │
│  │  ┌─────────────────────────────────────────────────────────────┐       │ │
│  │  │  CronJob: data-sync                                          │       │ │
│  │  │  Schedule: Every 5 minutes (for demo) / Midnight (realistic) │       │ │
│  │  │  Resources: Requests 4GB memory, NO LIMITS SET               │       │ │
│  │  └─────────────────────────────────────────────────────────────┘       │ │
│  └────────────────────────────────────────────────────────────────────────┘ │
│                                                                             │
│  ┌────────────────────────────────────────────────────────────────────────┐ │
│  │  Container Insights + Log Analytics                                     │ │
│  │  • Node CPU/Memory metrics                                              │ │
│  │  • Pod restart events                                                   │ │
│  │  • OOM kill logs                                                        │ │
│  │  • CronJob execution history                                            │ │
│  └────────────────────────────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────────────────────────────┘
             │                              │
             ▼                              ▼
    ┌──────────────────┐          ┌──────────────────┐
    │  Azure SQL       │          │  Storage Account │
    │  (metadata)      │          │  (data files)    │
    └──────────────────┘          └──────────────────┘
```

## The Failure Scenario

### Visible Symptom
- Every ~5 minutes (in demo) or midnight (in "realistic" mode), web-api pods crash
- Users see 503 errors for 10-15 minutes
- Pods recover automatically, then crash again at the next cycle

### What Actually Happens

1. **break.ps1** creates a CronJob that requests 4GB memory with NO limits
2. CronJob runs on schedule
3. Node runs out of allocatable memory
4. Kubernetes OOM-kills pods, starting with lowest priority (web-api)
5. web-api pods restart, but CronJob is still running
6. Crash loop continues until CronJob completes (~15 min of fake work)

### Why This Is Hard to Debug Manually

- web-api pods look like they have a memory leak (they keep crashing!)
- No traffic spike at the crash time
- Crashes happen on a schedule → but who checks pod events at midnight?
- Need to correlate:
  - Node memory pressure events
  - Pod OOM kill logs
  - CronJob execution schedule
  - Resource requests/limits across namespaces

## How Deep Investigation Solves This

The SRE Agent will:

1. **Initial Investigation**
   - Check web-api pod status (CrashLoopBackOff or frequent restarts)
   - Query Container Insights for pod events
   - Find OOMKilled termination reason

2. **Hypothesis Generation**
   - Hypothesis 1: "web-api has memory leak" → Will be invalidated (memory is fine when running)
   - Hypothesis 2: "Traffic spike causing OOM" → Will be invalidated (low traffic at crash time)
   - Hypothesis 3: "Resource contention from other workloads" → Will be validated

3. **Hypothesis Validation**
   - Queries node-level memory metrics
   - **Finds memory spike correlating with crash times**
   - Checks all pods running at that time
   - **Discovers CronJob with 4GB memory request, no limits**
   - Correlates CronJob schedule with crash times

4. **Conclusion**
   - Root Cause: CronJob causing node memory pressure, evicting web-api pods
   - Recommendation: Add memory limits to CronJob, or use separate node pool

## Setup Instructions

### Prerequisites

- Azure CLI installed and logged in
- PowerShell 7+
- kubectl installed
- Contributor access to your subscription
- Quota for AKS (Standard_D4s_v3 nodes)

### Deploy

```powershell
cd scenarios/03-aks-midnight-crash
./scripts/deploy.ps1
```

This deploys:
- AKS cluster with Container Insights enabled
- Production namespace with web-api, worker, redis deployments
- Batch-jobs namespace (empty initially)
- Log Analytics workspace with full Kubernetes diagnostics

Deployment takes approximately 10-15 minutes.

### Test Healthy State

```powershell
./scripts/status.ps1
```

All pods should be Running with 0 restarts.

### Break It

```powershell
./scripts/break.ps1
```

This creates the memory-hungry CronJob that runs every 5 minutes.

### Wait for Crash

```powershell
# Watch for the crash (happens every 5 minutes)
./scripts/status.ps1

# Or watch in real-time
kubectl get pods -n production -w
```

Now use SRE Agent:
> "Our web-api pods keep crashing periodically. What's causing the restarts?"

### Fix It

```powershell
./scripts/fix.ps1
```

This deletes the problematic CronJob.

### Teardown

```powershell
./scripts/teardown.ps1
```

## Expected Investigation Findings

| Phase | Finding |
|-------|---------|
| Initial | web-api pods have multiple restarts |
| Initial | Pod termination reason: OOMKilled |
| Initial | Crashes happen on a regular schedule |
| Hypothesis | "Resource contention" hypothesis generated |
| Validation | Node memory spikes correlate with crash times |
| Validation | CronJob `data-sync` runs at same schedule |
| Validation | CronJob requests 4GB memory, no limits |
| Conclusion | Root cause: CronJob causing node memory pressure |

## Files

```
03-aks-midnight-crash/
├── README.md                    # This file
├── infra/
│   ├── main.bicep              # Main deployment template
│   └── modules/
│       ├── monitoring.bicep    # Log Analytics
│       └── aks.bicep           # AKS cluster with Container Insights
├── k8s/
│   ├── production/
│   │   ├── namespace.yaml
│   │   ├── web-api.yaml        # Deployment + Service
│   │   ├── worker.yaml         # Deployment
│   │   └── redis.yaml          # Deployment + Service
│   ├── batch-jobs/
│   │   └── namespace.yaml
│   └── cronjob-evil.yaml       # The problematic CronJob (applied by break.ps1)
├── scripts/
│   ├── deploy.ps1
│   ├── break.ps1
│   ├── fix.ps1
│   ├── status.ps1
│   └── teardown.ps1
└── investigation-guide.md
```
