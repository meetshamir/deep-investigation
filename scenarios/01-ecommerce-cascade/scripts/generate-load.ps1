# generate-load.ps1 - Generate traffic for Scenario 1: E-Commerce Cascade

#Requires -Version 7.0

param(
    [int]$DurationSeconds = 90,
    [int]$RequestsPerSecond = 50,
    [switch]$Heavy  # Use -Heavy for more aggressive load that guarantees throttling
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScenarioDir = Split-Path -Parent $ScriptDir
$SharedDir = Join-Path (Split-Path -Parent (Split-Path -Parent $ScenarioDir)) "shared"

# Import common functions
. (Join-Path $SharedDir "common.ps1")

Write-Status "========================================" -Type "Info"
Write-Status "Scenario 1: E-Commerce Cascade - LOAD" -Type "Info"
Write-Status "========================================" -Type "Info"

# Load configuration
$configPath = Join-Path $ScenarioDir "config.json"
if (-not (Test-Path $configPath)) {
    Write-Status "Configuration not found. Run deploy.ps1 first." -Type "Error"
    exit 1
}

$config = Get-Content $configPath | ConvertFrom-Json

Write-Status "Web Target: $($config.webAppUrl)"
Write-Status "API Target: $($config.apiAppUrl)"
Write-Status "Duration: $DurationSeconds seconds"
Write-Status "Rate: $RequestsPerSecond requests/second"
if ($Heavy) {
    Write-Status "Mode: HEAVY (parallel stress test with writes)" -Type "Warning"
}
Write-Status ""

if ($config.status -eq "broken") {
    Write-Status "SCENARIO IS BROKEN - expect high latency and errors!" -Type "Warning"
    Write-Status ""
}

# Heavy mode uses the /stress-heavy endpoint with parallel connections
# This is much more effective at triggering CosmosDB throttling
if ($Heavy) {
    Write-Status "Running HEAVY stress test (parallel writes to CosmosDB)..."
    Write-Status "This will trigger HTTP 429 throttling when CosmosDB RU/s is low."
    Write-Status ""
    
    $parallelJobs = 5
    $writesPerJob = 100
    $startTime = Get-Date
    
    # Run parallel stress tests
    $jobs = 1..$parallelJobs | ForEach-Object {
        Start-Job -ArgumentList $config.apiAppUrl, $writesPerJob -ScriptBlock {
            param($apiUrl, $writes)
            try {
                $result = Invoke-RestMethod "$apiUrl/stress-heavy?n=$writes" -TimeoutSec 120
                return @{
                    success = $true
                    throttled = $result.throttled
                    slowRequests = $result.slowRequests
                    totalRUs = $result.totalRUs
                    durationMs = $result.durationMs
                }
            } catch {
                # Try to parse JSON error response
                $responseBody = $_.ErrorDetails.Message
                if ($responseBody) {
                    $errData = $responseBody | ConvertFrom-Json
                    return @{
                        success = $false
                        throttled = $errData.throttled
                        slowRequests = $errData.slowRequests
                        totalRUs = $errData.totalRUs
                        durationMs = $errData.durationMs
                    }
                }
                return @{ success = $false; error = $_.Exception.Message }
            }
        }
    }
    
    Write-Status "Started $parallelJobs parallel stress workers..."
    Write-Status "Each worker sends $writesPerJob write requests to CosmosDB."
    Write-Status ""
    
    # Wait for completion
    $null = $jobs | Wait-Job -Timeout 180
    $results = $jobs | Receive-Job
    $jobs | Remove-Job -Force
    
    $duration = ((Get-Date) - $startTime).TotalSeconds
    $totalThrottled = ($results | Measure-Object -Property throttled -Sum).Sum
    $totalSlowRequests = ($results | Measure-Object -Property slowRequests -Sum).Sum
    $totalRUs = ($results | Measure-Object -Property totalRUs -Sum).Sum
    
    Write-Status "========================================"
    Write-Status "Heavy stress test complete!" -Type "Success"
    Write-Status "========================================"
    Write-Status ""
    Write-Status "Results:"
    Write-Status "  Duration: $([math]::Round($duration, 1)) seconds"
    Write-Status "  Total writes attempted: $($parallelJobs * $writesPerJob)"
    Write-Status "  Total RUs consumed: $totalRUs"
    Write-Status "  Throttled requests (429): $totalThrottled" -Type $(if ($totalThrottled -gt 0) { "Warning" } else { "Info" })
    Write-Status "  Slow requests (>100ms): $totalSlowRequests" -Type $(if ($totalSlowRequests -gt 20) { "Warning" } else { "Info" })
    
    if ($totalThrottled -gt 0) {
        Write-Status ""
        Write-Status "SUCCESS: Throttling detected!" -Type "Success"
        Write-Status "CosmosDB returned HTTP 429 errors due to low RU/s limit."
        Write-Status "This demonstrates the cascade failure scenario."
    } elseif ($totalSlowRequests -gt 20) {
        Write-Status ""
        Write-Status "High latency detected but no explicit throttling." -Type "Warning"
        Write-Status "The SDK may be handling retries internally."
    }
    
    Write-Status ""
    Write-Status "Run ./status.ps1 to see Application Insights metrics"
    exit 0
}

Write-Status "Generating standard load..."

$startTime = Get-Date
$endTime = $startTime.AddSeconds($DurationSeconds)
$requestCount = 0
$errorCount = 0
$totalLatency = 0

# Mix of web and API endpoints - simulating real user traffic
# Weight determines probability of selecting each endpoint
# POST/checkout operations consume more CosmosDB RUs (10-15 RU each vs 1-5 for reads)
$endpoints = @(
    @{ Base = "web"; Path = "/"; Weight = 10; Method = "GET" }                    # Homepage
    @{ Base = "api"; Path = "/products"; Weight = 20; Method = "GET" }            # Browse products (5 RU)
    @{ Base = "api"; Path = "/products/1?category=electronics"; Weight = 15; Method = "GET" }  # Single product
    @{ Base = "api"; Path = "/products/2?category=electronics"; Weight = 10; Method = "GET" }  # Single product
    @{ Base = "api"; Path = "/products/3?category=electronics"; Weight = 10; Method = "GET" }  # Single product
    @{ Base = "api"; Path = "/health"; Weight = 5; Method = "GET" }               # Health check
    @{ Base = "api"; Path = "/checkout"; Weight = 30; Method = "POST"; Body = $true }  # Checkout (15+ RU - THE EXPENSIVE ONE!)
)

# Build weighted array
$weightedEndpoints = @()
foreach ($ep in $endpoints) {
    for ($i = 0; $i -lt $ep.Weight; $i++) {
        $weightedEndpoints += $ep
    }
}

# Pre-create some carts with items for checkout operations
Write-Status "Setting up test carts for checkout operations..."
$sessionIds = @()
for ($i = 1; $i -le 20; $i++) {
    $sessionId = [guid]::NewGuid().ToString()
    $sessionIds += $sessionId
    
    # Add items to cart via API
    $cartBody = @{
        sessionId = $sessionId
        productId = (1..5 | Get-Random).ToString()
        quantity = Get-Random -Minimum 1 -Maximum 5
    } | ConvertTo-Json
    
    try {
        Invoke-RestMethod -Uri "$($config.apiAppUrl)/cart" -Method POST -Body $cartBody -ContentType "application/json" -TimeoutSec 10 -ErrorAction SilentlyContinue | Out-Null
    } catch {
        # Ignore cart setup errors
    }
}
Write-Status "Created $($sessionIds.Count) test carts"
Write-Status ""

$throttleCount = 0

while ((Get-Date) -lt $endTime) {
    $batchStart = Get-Date
    
    for ($i = 0; $i -lt $RequestsPerSecond; $i++) {
        $endpoint = $weightedEndpoints | Get-Random
        $baseUrl = if ($endpoint.Base -eq "web") { $config.webAppUrl } else { $config.apiAppUrl }
        $url = "$baseUrl$($endpoint.Path)"
        
        $requestStart = Get-Date
        try {
            $params = @{
                Uri = $url
                TimeoutSec = 30
                UseBasicParsing = $true
                ErrorAction = "Stop"
            }
            
            # Handle POST requests with body (checkout)
            if ($endpoint.Method -eq "POST" -and $endpoint.Body) {
                $params.Method = "POST"
                $params.ContentType = "application/json"
                # Use a random session ID for checkout
                $checkoutBody = @{
                    sessionId = $sessionIds | Get-Random
                    paymentInfo = @{ method = "card"; token = "test_token" }
                } | ConvertTo-Json
                $params.Body = $checkoutBody
            }
            
            $response = Invoke-WebRequest @params
            $latency = ((Get-Date) - $requestStart).TotalMilliseconds
            $totalLatency += $latency
            $requestCount++
            
            if ($latency -gt 5000) {
                Write-Host "S" -NoNewline -ForegroundColor Yellow  # Slow
            } elseif ($latency -gt 1000) {
                Write-Host "." -NoNewline -ForegroundColor Yellow
            } else {
                Write-Host "." -NoNewline -ForegroundColor Green
            }
        } catch {
            $errorCount++
            $statusCode = $_.Exception.Response.StatusCode.value__
            if ($statusCode -eq 429) {
                $throttleCount++
                Write-Host "T" -NoNewline -ForegroundColor Red  # Throttled!
            } else {
                Write-Host "x" -NoNewline -ForegroundColor Red
            }
        }
    }
    
    # Wait for the rest of the second
    $elapsed = ((Get-Date) - $batchStart).TotalMilliseconds
    if ($elapsed -lt 1000) {
        Start-Sleep -Milliseconds (1000 - $elapsed)
    }
}

Write-Host ""
Write-Status ""
Write-Status "========================================"
Write-Status "Load generation complete!" -Type "Success"
Write-Status "========================================"
Write-Status ""
Write-Status "Results:"
Write-Status "  Total requests: $requestCount"
Write-Status "  Errors: $errorCount"
Write-Status "  Throttled (429): $throttleCount" -Type $(if ($throttleCount -gt 0) { "Warning" } else { "Info" })

if ($requestCount -gt 0) {
    $avgLatency = [math]::Round($totalLatency / $requestCount, 0)
    $color = if ($avgLatency -gt 5000) { "Error" } elseif ($avgLatency -gt 1000) { "Warning" } else { "Success" }
    Write-Status "  Average latency: ${avgLatency}ms" -Type $color
}

if ($throttleCount -gt 0) {
    Write-Status ""
    Write-Status "Throttling detected! CosmosDB is returning HTTP 429 errors." -Type "Warning"
    Write-Status "This indicates the cascade failure is occurring."
}

Write-Status ""
Write-Status "Run ./status.ps1 to see detailed metrics"
