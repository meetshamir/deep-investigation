# Scenario 2: The Silent Processor

## Overview

This scenario demonstrates a **silent failure pattern** - one of the hardest types of issues to diagnose manually. Files are uploaded to blob storage, but they're never processed. No visible errors in the portal, no alerts firing.

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                                                                             │
│   ┌──────────────┐      ┌──────────────┐      ┌──────────────────────────┐ │
│   │              │      │              │      │                          │ │
│   │    Blob      │─────▶│  Event Grid  │─────▶│  Function App            │ │
│   │   Storage    │      │  Trigger     │      │  (Blob Processor)        │ │
│   │              │      │              │      │                          │ │
│   └──────────────┘      └──────────────┘      └────────────┬─────────────┘ │
│                                                            │               │
│                                                            ▼               │
│                         ┌──────────────┐      ┌──────────────────────────┐ │
│                         │              │      │                          │ │
│                         │   Key Vault  │◀─────│     SQL Database         │ │
│                         │  (Secrets)   │      │     (Metadata)           │ │
│                         │              │      │                          │ │
│                         └──────────────┘      └──────────────────────────┘ │
│                                                                             │
│   ┌──────────────────────────────────────────────────────────────────────┐ │
│   │  Monitoring: Log Analytics + Application Insights + Diagnostic Logs  │ │
│   └──────────────────────────────────────────────────────────────────────┘ │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

## The Failure Scenario

### Visible Symptom
- Files uploaded to blob storage are never processed
- No new records appear in the SQL database
- No alerts, no visible errors in the portal

### What Actually Happens

1. **break.ps1** rotates the SQL connection string in Key Vault
2. But it does NOT restart the Function App
3. Function App still has the **old (now invalid) connection string cached**
4. When blobs are uploaded:
   - Event Grid fires successfully ✓
   - Function App executes ✓
   - Function tries to connect to SQL with old credentials ✗
   - Connection fails, exception thrown
   - Exception logged to Application Insights (but who's watching?)
5. **No dead-letter queue configured on Event Grid** = events disappear silently

### Why This Is Hard to Debug Manually

- Event Grid shows "delivered" (it did deliver to the function!)
- Function App shows "running" (it is running!)
- No alerts configured for SQL connection failures
- Need to correlate:
  - Activity Log (Key Vault secret rotation timestamp)
  - Application Insights (function exceptions)
  - Event Grid delivery logs
  - Function execution logs

## How Deep Investigation Solves This

The SRE Agent will:

1. **Initial Investigation**
   - Check Event Grid delivery status (looks fine)
   - Check Function App health (looks fine)
   - Query Application Insights for exceptions (finds SQL connection errors!)

2. **Hypothesis Generation**
   - Hypothesis 1: "Event Grid not delivering events" → Will be invalidated
   - Hypothesis 2: "Function App has runtime errors" → Will be validated
   - Hypothesis 3: "SQL Database is unavailable" → Will be invalidated

3. **Hypothesis Validation**
   - For Hypothesis 2, traces exception to SQL connection failure
   - Checks Activity Log for recent changes
   - **Finds Key Vault secret was rotated** at time T
   - Correlates: errors started exactly after secret rotation
   - Function App was NOT restarted after rotation

4. **Conclusion**
   - Root Cause: Stale SQL connection string after Key Vault rotation
   - Recommendation: Restart Function App to pick up new secret, or use Key Vault references with auto-refresh

## Setup Instructions

### Prerequisites

- Azure CLI installed and logged in
- PowerShell 7+
- Contributor access to your subscription

### Deploy

```powershell
cd scenarios/02-silent-processor
./scripts/deploy.ps1
```

This deploys:
- Storage Account with blob container
- Event Grid System Topic + Subscription
- Function App with Application Insights
- SQL Database
- Key Vault
- Log Analytics Workspace
- All diagnostic settings

Deployment takes approximately 5-8 minutes.

### Test Healthy State

```powershell
# Upload a test file
./scripts/generate-load.ps1

# Check that processing worked
./scripts/status.ps1
```

### Break It

```powershell
./scripts/break.ps1
```

This rotates the SQL connection string without restarting the function.

### Trigger Investigation

Upload more files and wait 2-3 minutes for them to NOT be processed:

```powershell
./scripts/generate-load.ps1
Start-Sleep -Seconds 180
./scripts/status.ps1  # Should show unprocessed files
```

Now use SRE Agent:
> "Files uploaded to blob storage are not being processed. What's wrong?"

### Fix It

```powershell
./scripts/fix.ps1
```

This restarts the Function App to pick up the new connection string.

### Teardown

```powershell
./scripts/teardown.ps1
```

## Expected Investigation Findings

When SRE Agent investigates, it should discover:

| Phase | Finding |
|-------|---------|
| Initial | Function App exceptions in Application Insights |
| Initial | SQL connection timeout errors |
| Hypothesis | "Stale credentials" hypothesis generated |
| Validation | Activity Log shows Key Vault secret rotation at time T |
| Validation | Function exceptions started at time T |
| Validation | Function App NOT restarted after rotation |
| Conclusion | Root cause: cached credentials after secret rotation |

## Files

```
02-silent-processor/
├── README.md                    # This file
├── infra/
│   ├── main.bicep              # Main deployment template
│   └── modules/
│       ├── monitoring.bicep    # Log Analytics + App Insights
│       ├── storage.bicep       # Storage + Event Grid
│       ├── function-app.bicep  # Function App + plan
│       ├── sql.bicep           # SQL Server + Database
│       └── keyvault.bicep      # Key Vault + secrets
├── apps/
│   └── blob-processor/         # Function App code
│       ├── host.json
│       ├── package.json
│       └── ProcessBlob/
│           ├── function.json
│           └── index.js
├── scripts/
│   ├── deploy.ps1
│   ├── break.ps1
│   ├── fix.ps1
│   ├── status.ps1
│   ├── generate-load.ps1
│   └── teardown.ps1
└── investigation-guide.md       # Detailed expected findings
