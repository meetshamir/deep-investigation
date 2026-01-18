# Scenario 2: The Silent Processor

## The Story

A data pipeline team notices something strange: files are being uploaded to blob storage, but they're never appearing in the SQL database. No errors in the portal. No alerts. No failed runs visible anywhere.

The team checks:
- "Is Event Grid working?" – Portal shows "healthy" ✓
- "Is the Function App running?" – Portal shows "running" ✓
- "Are files being uploaded?" – Yes, new files every minute ✓

Everything looks fine. But nothing is being processed.

This is the **silent failure** – one of the hardest types of issues to debug because there's nothing obviously wrong.

## The Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         THE DATA PIPELINE                                   │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│   User uploads file                                                         │
│         ↓                                                                   │
│   ┌─────────────┐       ┌─────────────┐       ┌─────────────────────────┐  │
│   │   Blob      │──────▶│  Event Grid │──────▶│  Function App           │  │
│   │   Storage   │ event │  Trigger    │ calls │  ProcessBlob()          │  │
│   └─────────────┘       └─────────────┘       └───────────┬─────────────┘  │
│                                                           │                 │
│                                                           │ writes         │
│                                                           ▼                 │
│                         ┌─────────────┐       ┌─────────────────────────┐  │
│                         │  Key Vault  │◀──────│  SQL Database           │  │
│                         │  (secrets)  │ auth  │  (metadata store)       │  │
│                         └─────────────┘       └─────────────────────────┘  │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

## The Silent Failure Explained

Here's what actually happens:

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         THE FAILURE CHAIN                                   │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  1. Security team rotates SQL password in Key Vault (standard practice)    │
│       ↓                                                                     │
│  2. Key Vault secret updated with new connection string                    │
│       ↓                                                                     │
│  3. Function App NOT restarted (oversight!)                                │
│       ↓                                                                     │
│  4. Function App still has OLD connection string cached                    │
│       ↓                                                                     │
│  5. Blob uploaded → Event Grid fires → Function executes...               │
│       ↓                                                                     │
│  6. Function tries SQL with old credentials → FAILS                       │
│       ↓                                                                     │
│  7. Event Grid shows "delivered" (it DID deliver!)                         │
│       ↓                                                                     │
│  8. Function App shows "running" (it IS running!)                          │
│       ↓                                                                     │
│  9. No dead-letter queue configured → Events vanish silently               │
│       ↓                                                                     │
│  10. Nobody watches Application Insights → Errors go unnoticed            │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

## Why This Is Hard to Debug

Every check returns "healthy":

| What You Check | What You See | Reality |
|---------------|--------------|---------|
| Event Grid status | ✅ Healthy | It IS healthy – it delivered the event |
| Function App status | ✅ Running | It IS running – and failing silently |
| Blob uploads | ✅ Working | Files are arriving correctly |
| SQL Database | ✅ Available | Database is fine, just can't authenticate |
| Alerts | ✅ No alerts | Nobody configured alerts for function exceptions |

The **only** place to find the problem: Application Insights exception logs and Key Vault audit events.

## How Deep Investigation Solves This

When you ask SRE Agent:
> "Files uploaded to blob storage are not being processed. What's wrong?"

### Phase 1: Initial Investigation

Deep Investigation starts by mapping the data flow:

```
🔍 Identifying data pipeline components...
   → Blob Storage: uploads container
   → Event Grid: blob-created subscription
   → Function App: ProcessBlob function
   → SQL Database: metadata store
   
🔍 Checking Event Grid delivery status...
   → Last 100 events: All marked "Delivered"
   → No delivery failures
   
🔍 Checking Function App execution...
   → Function executions: 100 in last hour
   → SUCCESS rate: 0% ⚠️
   → FAILURE rate: 100%
   
🔍 Querying Application Insights exceptions...
   → Found: "SqlException: Login failed for user 'sqladmin'"
   → Count: 100 occurrences
   → First occurrence: Friday 3:22 PM
```

**Initial Summary**: Function is executing but failing. SQL authentication errors.

### Phase 2: Hypothesis Generation

Based on the evidence, Deep Investigation generates hypotheses:

1. **"SQL Database credentials are wrong"**
   - Evidence: SQL login failures
   - Validation: Check if credentials match between Function App and SQL
   
2. **"SQL Database is unavailable"**
   - Evidence: SQL connection errors
   - Validation: Check SQL Database health
   
3. **"Recent credential rotation caused stale config"**
   - Evidence: Authentication failure pattern
   - Validation: Check Key Vault audit logs for recent changes

### Phase 3: Hypothesis Validation

#### Hypothesis 1: Wrong Credentials ✅ VALIDATED
```
🔍 Checking Function App configuration...
   → SqlConnectionString configured via Key Vault reference
   → Key Vault secret last updated: Friday 3:15 PM
   
🔍 Checking Function App restart history...
   → Last restart: Wednesday 10:00 AM
   → Key Vault update: Friday 3:15 PM
   → ⚠️ Function was NOT restarted after secret update
   
🔍 Checking cached connection string...
   → Function App has STALE credentials
```

#### Hypothesis 2: SQL Unavailable ❌ INVALIDATED
```
🔍 Checking SQL Database health...
   → Status: Online
   → Connections: 15 active
   → DTU usage: 23%
   → Conclusion: SQL is healthy and accepting connections
```

#### Hypothesis 3: Credential Rotation ✅ VALIDATED (Root Cause)
```
🔍 Querying Key Vault audit logs...
   → Event: SecretSet
   → Secret: SqlConnectionString
   → Time: Friday 3:15 PM
   → User: securityteam@contoso.com
   
🔍 Querying Activity Log...
   → No Function App restart after 3:15 PM
   
📊 Correlating timelines...
   → Secret rotation: Friday 3:15 PM
   → First SQL error: Friday 3:22 PM (7 min later, cached conn expired)
   → MATCH!
```

### Phase 4: Conclusion

```
╔══════════════════════════════════════════════════════════════════════════════╗
║                          ROOT CAUSE ANALYSIS REPORT                          ║
╠══════════════════════════════════════════════════════════════════════════════╣
║                                                                              ║
║  ROOT CAUSE: Stale Credentials After Key Vault Secret Rotation              ║
║                                                                              ║
║  TIMELINE:                                                                   ║
║  • Friday 3:15 PM - SQL connection string rotated in Key Vault              ║
║  • Friday 3:15 PM - Function App NOT restarted (oversight)                  ║
║  • Friday 3:22 PM - First SQL authentication failure                        ║
║  • Friday 3:22 PM onwards - All blob processing failing silently            ║
║                                                                              ║
║  WHY IT WAS SILENT:                                                          ║
║  • Event Grid shows "delivered" because function DID execute                ║
║  • Function App shows "running" because it IS running                        ║
║  • No dead-letter queue configured for Event Grid                           ║
║  • No alerts configured for function exceptions                              ║
║                                                                              ║
║  EVIDENCE:                                                                   ║
║  • Key Vault audit: SecretSet at 3:15 PM by securityteam@                   ║
║  • App Insights: SqlException starting at 3:22 PM                           ║
║  • Activity Log: No Function App restart after secret rotation              ║
║                                                                              ║
║  RECOMMENDATIONS:                                                            ║
║  1. IMMEDIATE: Restart Function App to pick up new secret                   ║
║  2. Enable Key Vault secret auto-refresh in Function App                    ║
║  3. Configure Event Grid dead-letter queue                                  ║
║  4. Add alert on Function App exception rate > 1%                           ║
║  5. Document secret rotation procedure to include app restart               ║
║                                                                              ║
╚══════════════════════════════════════════════════════════════════════════════╝
```

## The "Aha!" Moment

What makes this scenario powerful is the **correlation across different data sources**:

```
Key Vault Audit Log          Application Insights          Activity Log
      │                              │                           │
      │  SecretSet                   │                           │
      │  3:15 PM                     │                           │
      ▼                              │                           │
──────●───────────────────────────────────────────────────────────────▶ time
      │                              │                           │
      │                              │  SqlException             │
      │                              │  3:22 PM                  │
      │                              ▼                           │
─────────────────────────────────────●────────────────────────────────▶ time
                                     │                           │
                                     │                   No restart
                                     │                   after 3:15 PM
                                     │                           │
                                     │                           ▼
─────────────────────────────────────────────────────────────────●────▶ time
```

No single data source tells the whole story. Only by correlating all three can you find the root cause.

## Try It Yourself

```powershell
cd samples/deep-investigation/scenarios/02-silent-processor

# Deploy (~5-8 minutes)
./scripts/deploy.ps1

# Test healthy state
./scripts/generate-load.ps1
./scripts/status.ps1

# Break it (rotate secret without restart)
./scripts/break.ps1

# Generate load (files that won't be processed)
./scripts/generate-load.ps1

# Wait for failures to accumulate
Start-Sleep -Seconds 180

# Check status (should show errors in App Insights)
./scripts/status.ps1

# Now use SRE Agent:
# "Files uploaded to blob storage are not being processed"

# After investigation, fix it
./scripts/fix.ps1

# Clean up
./scripts/teardown.ps1
```

## What You'll Learn

This scenario demonstrates:

1. **Silent Failure Detection** - Finding issues when everything looks "healthy"
2. **Multi-Source Correlation** - Combining Key Vault audits, App Insights, and Activity Log
3. **Timeline Analysis** - Matching event times across different systems
4. **Root Cause vs Symptoms** - SQL errors are the symptom; stale secrets are the cause

## Key Insight

> "Just because every component reports 'healthy' doesn't mean the system is healthy. Deep Investigation looks at the **interactions** between components, not just the components themselves."

## Next Steps

- Try [Scenario 3: AKS Midnight Crash](./03-aks-midnight-crash.md) for time-based patterns
- Read the [Overview](./00-overview.md) for more on how Deep Investigation works
