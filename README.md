# SRE Agent Deep Investigation Demo

This sample collection demonstrates the **Deep Investigation** feature of SRE Agent - an autonomous, hypothesis-driven root cause analysis (RCA) capability that traces complex failures across multiple Azure resources.

## What is Deep Investigation?

Deep Investigation is a 4-phase incident analysis feature that:

1. **Initial Investigation** - Gathers context, selects appropriate tools, analyzes logs and metrics
2. **Hypothesis Generation** - Creates 1-3 root cause hypotheses based on evidence
3. **Hypothesis Validation** - Validates hypotheses in parallel with up to 3 concurrent validations
4. **Conclusion** - Generates a comprehensive report with root cause determination and recommendations

Unlike simple log queries, Deep Investigation:
- Generates multiple hypotheses and validates them with evidence
- Correlates signals across different resource types (metrics, logs, activity logs)
- Identifies non-obvious root causes hidden in dependency chains
- Produces visualizations as part of the investigation report

## Scenarios

| Scenario | Description | Complexity | Key Learning |
|----------|-------------|------------|--------------|
| [01-ecommerce-cascade](./scenarios/01-ecommerce-cascade/) | Latency cascade from CosmosDB throttling | Medium | Cross-resource metric correlation |
| [02-silent-processor](./scenarios/02-silent-processor/) | Silent failures after secret rotation | Hard | Activity Log correlation with app errors |
| [03-aks-midnight-crash](./scenarios/03-aks-midnight-crash/) | Periodic crashes from noisy neighbor | Hard | Temporal pattern detection in K8s |

## Prerequisites

- Azure subscription with Owner or Contributor access
- Azure CLI installed and logged in (`az login`)
- PowerShell 7+ recommended
- Sufficient quota in your region (West US recommended):
  - Container Apps: 4 cores
  - AKS: Standard_D4s_v3 nodes (2 nodes)
  - CosmosDB: 4000 RU/s

## Quick Start

```powershell
# Clone the repository
git clone https://github.com/microsoft/sre-agent.git
cd sre-agent/samples/deep-investigation

# Pick a scenario and deploy
cd scenarios/02-silent-processor
./scripts/deploy.ps1

# Wait for deployment (~5-10 minutes)

# Break the scenario to trigger investigation
./scripts/break.ps1

# Generate some load (if applicable)
./scripts/generate-load.ps1

# Now use SRE Agent to investigate!
# In Azure Portal, navigate to your resource and ask:
# "Why are my blob uploads not being processed?"

# After investigation, you can fix and re-break
./scripts/fix.ps1
./scripts/break.ps1

# Clean up when done
./scripts/teardown.ps1
```

## How Each Scenario Works

### Break/Fix Cycle

Each scenario includes:

| Script | Purpose |
|--------|---------|
| `deploy.ps1` | Deploys all infrastructure with full telemetry |
| `break.ps1` | Injects the failure (idempotent, can run multiple times) |
| `fix.ps1` | Restores healthy state |
| `status.ps1` | Shows current health status |
| `generate-load.ps1` | Creates realistic traffic patterns |
| `teardown.ps1` | Deletes all resources |

### Telemetry Stack

Every scenario deploys comprehensive monitoring:

- **Log Analytics Workspace** - Central log sink
- **Application Insights** - Application telemetry with dependency tracking
- **Diagnostic Settings** - Enabled on ALL resources
- **Activity Log** - Automatically captured for resource changes

This ensures SRE Agent has access to:
- Application logs and traces
- Resource metrics (CPU, memory, latency, errors)
- Dependency call tracking
- Configuration changes (Activity Log)

## Blog Posts

For detailed walkthroughs, see our blog series:

1. [Overview: Deep Investigation Explained](./docs/00-overview.md)
2. [Scenario 1: Tracing a Latency Cascade](./docs/01-ecommerce-cascade.md)
3. [Scenario 2: Finding Silent Failures](./docs/02-silent-processor.md)
4. [Scenario 3: Catching the Midnight Crasher](./docs/03-aks-midnight-crash.md)

## Cost Considerations

| Scenario | Estimated Monthly Cost (if left running) |
|----------|------------------------------------------|
| 01-ecommerce-cascade | ~$50-70 |
| 02-silent-processor | ~$30-50 |
| 03-aks-midnight-crash | ~$100-150 |

**Recommendation**: Use `teardown.ps1` when not actively demoing. Each scenario can be redeployed in 5-10 minutes.

## Contributing

Found an issue or have a scenario idea? Please open an issue or PR!

## License

This project is licensed under the MIT License - see the [LICENSE](../../LICENSE) file for details.
