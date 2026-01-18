# Scenario 3: The Midnight Crash

## The Story

Every night, sometime after midnight, the on-call engineer gets paged: **"web-api pods are CrashLoopBackOff"**. By the time they wake up and check, the pods have recovered. The next night, it happens again.

The team investigates:
- "Memory leak in web-api?" – Memory looks fine during the day
- "Traffic spike at midnight?" – Traffic is actually LOW at night
- "Bad deployment?" – No deployments in weeks
- "External dependency issue?" – All dependencies healthy

It's a mystery. The crashes are reproducible but unexplainable.

What the team doesn't know: a CronJob that runs data synchronization every night is starving the cluster of resources.

## The Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              AKS CLUSTER                                    │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌────────────────────────────────────────────────────────────────────────┐ │
│  │  Namespace: production                                                  │ │
│  │                                                                         │ │
│  │  ┌──────────────────┐  ┌──────────────────┐  ┌──────────────────┐     │ │
│  │  │   web-api        │  │   worker         │  │   redis          │     │ │
│  │  │   ★★☆ Low Pri    │  │   ★★★ Med Pri    │  │   ★★★★ High Pri  │     │ │
│  │  │   3 replicas     │  │   2 replicas     │  │   1 replica      │     │ │
│  │  │   256MB req      │  │   128MB req      │  │   128MB req      │     │ │
│  │  └──────────────────┘  └──────────────────┘  └──────────────────┘     │ │
│  │                                                                         │ │
│  └────────────────────────────────────────────────────────────────────────┘ │
│                                                                             │
│  ┌────────────────────────────────────────────────────────────────────────┐ │
│  │  Namespace: batch-jobs                                                  │ │
│  │                                                                         │ │
│  │  ┌─────────────────────────────────────────────────────────────┐       │ │
│  │  │   CronJob: data-sync                                         │       │ │
│  │  │   Schedule: */5 * * * * (every 5 min for demo)               │       │ │
│  │  │   Memory Request: 4GB (!!!)                                  │       │ │
│  │  │   Memory Limit: NONE (!!!)                                   │       │ │
│  │  │   Duration: ~10 minutes                                      │       │ │
│  │  └─────────────────────────────────────────────────────────────┘       │ │
│  │                                                                         │ │
│  └────────────────────────────────────────────────────────────────────────┘ │
│                                                                             │
│  Node: Standard_D4s_v3 (16GB RAM, ~14GB allocatable)                       │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

## The Crash Explained

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                    THE PERIODIC CRASH PATTERN                               │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  TIMELINE (repeats every 5 minutes in demo, midnight in production):       │
│                                                                             │
│  T+0:00  CronJob triggers, schedules Job                                   │
│      ↓                                                                      │
│  T+0:05  Job pod starts, requests 4GB memory                               │
│      ↓                                                                      │
│  T+0:30  Job starts allocating memory (~3GB)                               │
│      ↓                                                                      │
│  T+1:00  Node memory pressure begins                                        │
│      ↓                                                                      │
│  T+1:30  Kubernetes evicts lowest priority pods (web-api) 💥               │
│      ↓                                                                      │
│  T+2:00  web-api pods restart, but Job still running                       │
│      ↓                                                                      │
│  T+2:30  web-api pods OOM-killed again (still not enough memory)           │
│      ↓                                                                      │
│  ...repeat for ~10 minutes...                                               │
│      ↓                                                                      │
│  T+10:00 Job completes, releases memory                                    │
│      ↓                                                                      │
│  T+10:30 web-api pods finally stable                                       │
│      ↓                                                                      │
│  T+15:00 Next CronJob cycle begins... 💥                                   │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

## Why This Is Hard to Debug

The symptoms point to the wrong place:

| What You See | What You Conclude | Reality |
|--------------|-------------------|---------|
| web-api pods crash | "web-api has a bug!" | web-api is fine |
| Crashes at same time | "Scheduled attack?" | It's a CronJob |
| Low traffic during crash | "Not load-related" | Different kind of load |
| Pods recover eventually | "Flaky infrastructure" | CronJob finished |
| No deployment correlation | "Random failures" | Scheduled failures |

The key insight needed: **What ELSE is running at that time?**

## How Deep Investigation Solves This

When you ask SRE Agent:
> "Our web-api pods keep crashing periodically. What's causing the restarts?"

### Phase 1: Initial Investigation

Deep Investigation starts by examining the crash pattern:

```
🔍 Querying Container Insights for pod status...
   → web-api pods: Multiple restarts detected
   → Restart times: 00:05, 05:05, 10:05, 15:05...
   → Pattern: Every ~5 minutes
   
🔍 Checking pod termination reasons...
   → Reason: OOMKilled
   → Exit Code: 137
   
🔍 Checking web-api memory usage before crash...
   → Memory usage: 180MB (well under 512MB limit)
   → ⚠️ Pod using normal memory but OOM-killed?
```

**Initial Summary**: Pods are being OOM-killed despite not exceeding their own limits. This suggests **node-level** memory pressure.

### Phase 2: Hypothesis Generation

1. **"web-api has a memory leak"**
   - Evidence: OOMKilled events
   - Validation: Check memory trend over time
   
2. **"Traffic spike causing memory pressure"**
   - Evidence: Periodic crashes
   - Validation: Correlate with request volume
   
3. **"Another workload is consuming resources"**
   - Evidence: Node-level OOM, not pod-level
   - Validation: Check what else runs at crash times

### Phase 3: Hypothesis Validation

#### Hypothesis 1: Memory Leak ❌ INVALIDATED
```
🔍 Analyzing web-api memory trend...
   → Memory between crashes: Stable 150-200MB
   → No growth pattern detected
   → Memory resets after crash (expected)
   → Conclusion: No memory leak
```

#### Hypothesis 2: Traffic Spike ❌ INVALIDATED
```
🔍 Checking request volume at crash times...
   → Requests at 00:05: 12/sec
   → Requests at 14:00: 145/sec
   → Conclusion: Crashes happen during LOW traffic
```

#### Hypothesis 3: Resource Contention ✅ VALIDATED
```
🔍 Querying node memory at crash times...
   → Node memory at 00:00: 65% used
   → Node memory at 00:05: 98% used ⚠️
   → Memory spike of 33% at crash time
   
🔍 Checking all pods running at 00:05...
   → production/web-api-xxx: 180MB
   → production/worker-xxx: 100MB
   → production/redis-xxx: 120MB
   → batch-jobs/data-sync-xxx: 3,200MB ⚠️⚠️⚠️
   
🔍 Investigating data-sync pod...
   → Type: Job (from CronJob)
   → CronJob: data-sync
   → Schedule: */5 * * * *
   → Memory Request: 4Gi
   → Memory Limit: NONE
   
📊 Correlating crash times with CronJob...
   → CronJob runs: 00:05, 05:05, 10:05...
   → Crashes happen: 00:06, 05:07, 10:06...
   → EXACT MATCH (crashes 1-2 min after job starts)
```

### Phase 4: Conclusion

```
╔══════════════════════════════════════════════════════════════════════════════╗
║                          ROOT CAUSE ANALYSIS REPORT                          ║
╠══════════════════════════════════════════════════════════════════════════════╣
║                                                                              ║
║  ROOT CAUSE: Noisy Neighbor - CronJob Resource Starvation                   ║
║                                                                              ║
║  TIMELINE (repeating every 5 minutes):                                      ║
║  • T+0:00 - CronJob "data-sync" triggers                                    ║
║  • T+0:05 - Job pod starts, requests 4GB memory                             ║
║  • T+1:00 - Node memory reaches 98%                                         ║
║  • T+1:30 - Kubernetes evicts web-api (lowest priority)                     ║
║  • T+10:00 - Job completes, pods recover                                    ║
║                                                                              ║
║  THE PROBLEM:                                                                ║
║  • CronJob requests 4GB memory with NO LIMIT                                ║
║  • Node only has ~14GB allocatable                                          ║
║  • When job runs, it starves other pods                                     ║
║  • web-api has lowest priority → evicted first                              ║
║                                                                              ║
║  EVIDENCE:                                                                   ║
║  • Node memory spikes to 98% when job runs                                  ║
║  • web-api crashes 1-2 min after job starts                                 ║
║  • web-api recovers when job completes                                      ║
║  • CronJob schedule matches crash times exactly                             ║
║                                                                              ║
║  RECOMMENDATIONS:                                                            ║
║  1. IMMEDIATE: Set memory limit on CronJob (e.g., 2GB)                      ║
║  2. Move batch jobs to separate node pool                                   ║
║  3. Use PodDisruptionBudgets for web-api                                    ║
║  4. Add monitoring for node memory pressure                                 ║
║  5. Review all CronJobs for resource limits                                 ║
║                                                                              ║
╚══════════════════════════════════════════════════════════════════════════════╝
```

## The Visualization

Deep Investigation can show the memory timeline:

```
Node Memory Usage
100% │           ╱╲              ╱╲              ╱╲
 80% │          ╱  ╲            ╱  ╲            ╱  ╲
 60% │─────────╱    ╲──────────╱    ╲──────────╱    ╲─────
 40% │        │      │        │      │        │      │
 20% │        │      │        │      │        │      │
  0% └────────┴──────┴────────┴──────┴────────┴──────┴────
     00:00  00:05  00:15    05:05  05:15    10:05  10:15
              ↑                ↑                ↑
         CronJob runs     CronJob runs    CronJob runs

web-api Pod Status
Running  ████░░░░████████████░░░░████████████░░░░████████
Crashed  ░░░░████░░░░░░░░░░░░████░░░░░░░░░░░░████░░░░░░░░
         00:00            05:00            10:00
```

## Try It Yourself

```powershell
cd samples/deep-investigation/scenarios/03-aks-midnight-crash

# Deploy (~10-15 minutes)
./scripts/deploy.ps1

# Check healthy state
./scripts/status.ps1

# Break it (deploy the evil CronJob)
./scripts/break.ps1

# Watch for crashes (run in separate terminal)
kubectl get pods -n production -w

# Or check status periodically
./scripts/status.ps1

# Now use SRE Agent:
# "Our web-api pods keep crashing periodically. What's causing the restarts?"

# After investigation, fix it
./scripts/fix.ps1

# Clean up
./scripts/teardown.ps1
```

## What You'll Learn

This scenario demonstrates:

1. **Temporal Pattern Detection** - Identifying that crashes follow a schedule
2. **Cross-Namespace Analysis** - Finding that a different namespace's workload causes the issue
3. **Node vs Pod Level Analysis** - Understanding that OOMKilled can be node-level pressure
4. **Priority Class Impact** - How Kubernetes eviction works based on priority

## Key Insight

> "When pods crash with OOMKilled but aren't exceeding their own memory limits, look at what ELSE is running on the node at that time."

## The "Noisy Neighbor" Pattern

This is a classic cloud-native anti-pattern:

1. **Unbounded Resource Requests**: Jobs that request large amounts but have no limits
2. **Shared Node Pools**: Batch and production workloads on the same nodes
3. **Missing Priority Classes**: No clear eviction order
4. **No Resource Quotas**: Namespaces can consume unlimited resources

Deep Investigation is particularly good at finding these because it:
- Looks across namespaces
- Correlates timing patterns
- Understands Kubernetes scheduling and eviction

## Next Steps

- Return to the [Overview](./00-overview.md) to learn more about Deep Investigation
- Try the other scenarios to see different failure patterns
