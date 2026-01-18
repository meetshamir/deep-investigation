# Deep Investigation: AI-Powered Root Cause Analysis for Complex Azure Incidents

## Introduction

When an incident strikes your production systems, finding the root cause quickly is critical. But modern cloud architectures are complex – a single user-facing symptom might involve dozens of interconnected services, each generating their own logs, metrics, and events.

**Deep Investigation** is a feature of SRE Agent that transforms how you perform root cause analysis. Instead of manually querying logs and correlating timestamps, Deep Investigation uses an AI-powered, hypothesis-driven approach to autonomously trace failures across your entire Azure environment.

## What Makes Deep Investigation Different?

Traditional monitoring tools answer specific questions: "What's the CPU usage?" or "How many 500 errors occurred?" But they require you to already know what to ask.

Deep Investigation works differently:

| Traditional Approach | Deep Investigation |
|---------------------|-------------------|
| You query specific metrics | AI determines what to query |
| You correlate timestamps manually | AI correlates across resources automatically |
| You form hypotheses in your head | AI generates and tests multiple hypotheses |
| You might miss non-obvious causes | AI explores beyond obvious symptoms |

## How Deep Investigation Works

Deep Investigation operates in four phases:

### Phase 1: Initial Investigation

The system gathers context about the incident:
- What resources are involved?
- What symptoms are being reported?
- What tools are available to investigate?

It then selects the appropriate diagnostic tools (Log Analytics queries, Azure Monitor metrics, Activity Logs, etc.) and gathers initial data.

### Phase 2: Hypothesis Generation

Based on the initial findings, the AI generates 1-3 root cause hypotheses. For example:
- "The API has a memory leak causing crashes"
- "A downstream dependency is throttling requests"
- "A recent deployment introduced a bug"

Each hypothesis is plausible given the evidence so far.

### Phase 3: Hypothesis Validation

This is where Deep Investigation shines. It validates each hypothesis **in parallel**, gathering evidence to support or refute each one:

- Checks specific metrics that would confirm the hypothesis
- Queries logs for corroborating evidence
- Examines Activity Logs for relevant changes
- Cross-references timestamps across resources

Hypotheses are marked as:
- ✅ **Validated** - Evidence supports this as the root cause
- ❌ **Invalidated** - Evidence contradicts this hypothesis
- ⚪ **Inconclusive** - Need more information

### Phase 4: Conclusion

The system synthesizes its findings into a comprehensive report:
- Root cause determination with supporting evidence
- Timeline of events
- Visualizations (charts, graphs) of key metrics
- Recommended remediation steps

## What Resources Does It Support?

Deep Investigation is **resource-type agnostic**. It dynamically selects tools based on what resources are involved:

| Resource Type | Tools Used |
|--------------|-----------|
| Container Apps | CPU/memory metrics, container logs, revision info |
| AKS | Node metrics, pod events, kubectl analysis |
| Function Apps | Scale controller logs, trigger diagnostics |
| CosmosDB | Request metrics, throttling (429) analysis |
| App Services | Application Insights, deployment logs |
| SQL Database | Query performance, connection metrics |
| Key Vault | Audit logs, secret access patterns |
| Event Grid | Delivery status, failure logs |
| Any Azure Resource | Azure Monitor metrics, Activity Log |

## Prerequisites

For Deep Investigation to work effectively, you need:

1. **Connected Resources** - Your Azure resources must be accessible to SRE Agent
2. **Diagnostic Settings Enabled** - Resources should send logs/metrics to Log Analytics
3. **Application Insights** - For application-level telemetry (recommended)
4. **RBAC Access** - Reader access minimum to the resources being investigated

## Try It Yourself

We've created three demo scenarios that showcase Deep Investigation's capabilities:

| Scenario | Description | What You'll Learn |
|----------|-------------|------------------|
| [E-Commerce Cascade](./01-ecommerce-cascade.md) | CosmosDB throttling causes cascading failures | Cross-resource metric correlation |
| [Silent Processor](./02-silent-processor.md) | Stale secrets cause silent failures | Activity Log correlation |
| [AKS Midnight Crash](./03-aks-midnight-crash.md) | CronJob causes periodic OOM kills | Temporal pattern detection |

Each scenario includes:
- Full infrastructure deployment (Bicep)
- Break/fix scripts to inject and resolve failures
- Expected investigation flow
- Step-by-step walkthrough

## Getting Started

```powershell
# Clone the repository
git clone https://github.com/microsoft/sre-agent.git
cd sre-agent/samples/deep-investigation

# Choose a scenario
cd scenarios/02-silent-processor

# Deploy (5-15 minutes depending on scenario)
./scripts/deploy.ps1

# Break it
./scripts/break.ps1

# Generate symptoms
./scripts/generate-load.ps1

# Now use SRE Agent to investigate!
```

## Best Practices for Deep Investigation

To get the most out of Deep Investigation:

1. **Enable Comprehensive Telemetry**
   - Turn on diagnostic settings for ALL resources
   - Use Application Insights for application tracing
   - Don't sample – capture everything (at least in dev/test)

2. **Describe Symptoms Clearly**
   - "Checkout is slow" → Good starting point
   - "HTTP 500 errors on /api/orders after 2pm" → Even better

3. **Let It Run**
   - Deep Investigation may take several minutes
   - It's doing thorough analysis, not just quick queries

4. **Review the Full Report**
   - Check validated AND invalidated hypotheses
   - The invalidated ones show what ISN'T the problem

## Conclusion

Deep Investigation represents a paradigm shift in incident response. Instead of playing detective with fragmented logs and metrics, you can now have an AI partner that autonomously explores, hypothesizes, and validates – giving you a comprehensive root cause analysis in minutes instead of hours.

Ready to try it? Head to one of our [demo scenarios](./01-ecommerce-cascade.md) and see Deep Investigation in action.
