# Scenario 1: The E-Commerce Cascade

## The Story

It's Monday morning. The on-call engineer's phone buzzes with alerts: **"High latency on checkout API"**. Customers are complaining that their shopping carts are timing out.

The team starts investigating:
- "Is Redis down?" – No, it's running
- "Is the API crashing?" – No, pods are healthy
- "Did someone deploy something?" – No deployments in the last week

Hours pass. The team is stuck. What they don't realize is that a well-meaning cost optimization last Friday reduced CosmosDB throughput – and the cascade has begun.

## The Cascade Explained

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         THE LATENCY CASCADE                                 │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  1. CosmosDB RU/s reduced (4000 → 400)                                     │
│       ↓                                                                     │
│  2. CosmosDB starts throttling (HTTP 429)                                  │
│       ↓                                                                     │
│  3. API retries with exponential backoff                                   │
│       ↓                                                                     │
│  4. API response time: 50ms → 5000ms                                       │
│       ↓                                                                     │
│  5. Connections held longer → Redis pool exhausted                         │
│       ↓                                                                     │
│  6. Frontend times out waiting for API                                     │
│       ↓                                                                     │
│  7. Users see: "Checkout failed, please try again"                         │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

## Why This Is Hard to Debug

The symptoms point everywhere except the actual cause:

| What You See | What You Conclude | Reality |
|--------------|-------------------|---------|
| Redis connection warnings | "Redis is the problem!" | Redis is fine, connections are just held too long |
| API high latency | "API has a bug!" | API is working correctly, waiting on CosmosDB |
| Frontend timeouts | "Network issue!" | Network is fine |
| CosmosDB looks "green" | "CosmosDB is fine" | It's throttling, but portal shows it "healthy" |

The **real** root cause (reduced RU/s) is buried in the Activity Log from 3 days ago.

## How Deep Investigation Solves This

Let's walk through what happens when you ask SRE Agent:
> "Our checkout is very slow and timing out. What's causing the latency?"

### Phase 1: Initial Investigation

Deep Investigation starts by gathering context:

```
🔍 Querying Application Insights for request latency...
   → API latency P95: 8,432ms (normally 120ms)
   
🔍 Checking dependency duration...
   → CosmosDB dependency: 7,890ms avg
   → Redis dependency: 45ms avg
   
🔍 Examining error rates...
   → HTTP 429 errors detected on CosmosDB calls
```

**Initial Summary**: High latency traced to CosmosDB dependency. HTTP 429 (Too Many Requests) errors suggest throttling.

### Phase 2: Hypothesis Generation

Based on the evidence, Deep Investigation generates hypotheses:

1. **"CosmosDB is overloaded due to traffic spike"**
   - Evidence: 429 errors, high dependency latency
   - Validation: Check request volume trends
   
2. **"CosmosDB throughput was reduced"**
   - Evidence: 429 errors suggest RU limit reached
   - Validation: Check Activity Log for RU changes
   
3. **"Redis connection pool exhaustion"**
   - Evidence: Redis warnings in logs
   - Validation: Check Redis connection metrics

### Phase 3: Hypothesis Validation

Deep Investigation validates each hypothesis in parallel:

#### Hypothesis 1: Traffic Spike ❌ INVALIDATED
```
🔍 Querying request volume...
   → Current requests/sec: 45
   → Last week average: 48
   → Conclusion: No traffic spike
```

#### Hypothesis 2: Throughput Reduced ✅ VALIDATED
```
🔍 Querying CosmosDB RU consumption...
   → Current consumption: 100% of provisioned
   → Provisioned RU/s: 400
   
🔍 Checking Activity Log...
   → Found: "Update throughput" event
   → Time: Friday 4:47 PM
   → Change: 4000 RU/s → 400 RU/s
   → User: costoptimization@contoso.com
   
📊 Correlating timelines...
   → Latency spike started: Friday 4:48 PM
   → RU change: Friday 4:47 PM
   → MATCH!
```

#### Hypothesis 3: Redis Pool Exhaustion ❌ INVALIDATED (Secondary Effect)
```
🔍 Checking Redis metrics...
   → Connection count: elevated but not maxed
   → Memory: 45% used
   → Conclusion: Redis is a SYMPTOM, not the cause
```

### Phase 4: Conclusion

Deep Investigation generates its final report:

```
╔══════════════════════════════════════════════════════════════════════════════╗
║                          ROOT CAUSE ANALYSIS REPORT                          ║
╠══════════════════════════════════════════════════════════════════════════════╣
║                                                                              ║
║  ROOT CAUSE: CosmosDB Throughput Throttling                                 ║
║                                                                              ║
║  TIMELINE:                                                                   ║
║  • Friday 4:47 PM - CosmosDB RU/s reduced from 4000 to 400                  ║
║  • Friday 4:48 PM - Latency increase begins                                 ║
║  • Monday 9:00 AM - Alerts triggered as traffic increased                   ║
║                                                                              ║
║  EVIDENCE:                                                                   ║
║  • Activity Log shows RU change by costoptimization@contoso.com             ║
║  • CosmosDB RU consumption at 100%                                          ║
║  • HTTP 429 errors in Application Insights                                  ║
║  • Latency correlates exactly with RU change time                           ║
║                                                                              ║
║  CASCADE EFFECT:                                                             ║
║  • CosmosDB throttling → API retry delays → Redis connection buildup        ║
║  • Frontend timeout = symptom of upstream throttling                        ║
║                                                                              ║
║  RECOMMENDATIONS:                                                            ║
║  1. Increase CosmosDB RU/s to previous level (4000)                         ║
║  2. Enable autoscale to handle variable load                                ║
║  3. Add alerting on RU consumption > 80%                                    ║
║  4. Review change management for database capacity changes                  ║
║                                                                              ║
╚══════════════════════════════════════════════════════════════════════════════╝
```

## Key Metrics Visualization

Deep Investigation can also generate visualizations:

```
CosmosDB RU Consumption
100%  │       ┌───────────────────────────────
 80%  │       │
 60%  │       │
 40%  │       │
 20%  │───────┘
  0%  └───────┬───────┬───────┬───────┬───────
         Thu     Fri     Sat     Sun     Mon
                  ↑
            RU reduction
```

## Try It Yourself

```powershell
cd samples/deep-investigation/scenarios/01-ecommerce-cascade

# Deploy (~10-15 minutes)
./scripts/deploy.ps1

# Test healthy state
./scripts/generate-load.ps1
./scripts/status.ps1

# Break it (reduce CosmosDB RU/s)
./scripts/break.ps1

# Generate load to trigger the cascade
./scripts/generate-load.ps1

# Check status (should show high latency)
./scripts/status.ps1

# Now use SRE Agent:
# "Our checkout is very slow and timing out. What's causing the latency?"

# After investigation, fix it
./scripts/fix.ps1

# Clean up
./scripts/teardown.ps1
```

## What You'll Learn

This scenario demonstrates:

1. **Cross-Resource Correlation** - How Deep Investigation traces from frontend → API → database
2. **Activity Log Analysis** - Finding configuration changes that caused issues
3. **Cascade Detection** - Understanding that symptoms often appear far from the root cause
4. **Metric Visualization** - Using charts to show the timeline of events

## Next Steps

- Try [Scenario 2: Silent Processor](./02-silent-processor.md) for a different type of failure
- Read the [Overview](./00-overview.md) for more on how Deep Investigation works
