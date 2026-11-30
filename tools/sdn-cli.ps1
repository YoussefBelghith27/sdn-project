# =====================================================================
#  tools\sdn-cli.ps1 - one command to set up, test, operate and debug the SDN lab
#  Windows + Docker Desktop.  Run through the wrapper:   .\sdn <command>
#  (sdn.cmd calls this script with -ExecutionPolicy Bypass)
# =====================================================================
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot   # repository root (this file lives in tools\)
Set-Location $Root

$Command = if ($args.Count -gt 0) { [string]$args[0] } else { 'help' }
$Rest = @(); if ($args.Count -gt 1) { $Rest = @($args[1..($args.Count - 1)] | ForEach-Object { [string]$_ }) }

# ---------------------------------------------------------------- helpers
function Info($m)  { Write-Host "[..] $m" -ForegroundColor Cyan }
function Ok($m)    { Write-Host "[OK] $m" -ForegroundColor Green }
function Warn($m)  { Write-Host "[!!] $m" -ForegroundColor Yellow }
function Fail($m)  { Write-Host "[KO] $m" -ForegroundColor Red; exit 1 }
function Title($m) { Write-Host ""; Write-Host "=== $m ===" -ForegroundColor Yellow }

function Get-Config {
    $cfg = [ordered]@{
        SDN_SUBNET = '172.33.0.0/24'; RYU_IP = '172.33.0.10'
        NODE1_IP = '172.33.0.11'; NODE2_IP = '172.33.0.12'
        NODE1_OVERLAY_IP = '10.0.0.1'; NODE2_OVERLAY_IP = '10.0.0.2'; OVERLAY_PREFIX = '24'
        VXLAN_VNI = '100'; VXLAN_PORT = '4789'; OVERLAY_MTU = '1450'
        REST_BIND = '127.0.0.1'; REST_PORT = '8080'; OPENFLOW_PORT = '6653'; FW_PRIORITY = '200'
    }
    $envFile = Join-Path $Root '.env'
    if (Test-Path $envFile) {
        foreach ($line in Get-Content $envFile) {
            if ($line -match '^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$') { $cfg[$Matches[1]] = $Matches[2].Trim('"') }
        }
    }
    return $cfg
}
$C = Get-Config

function Invoke-Native {
    # run a native command, return its exit code without throwing
    $exe = $args[0]; $rest = @(); if ($args.Count -gt 1) { $rest = $args[1..($args.Count - 1)] }
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $exe @rest | Out-Host          # show the output, return only the exit code
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    return $code
}
function Quiet {
    $exe = $args[0]; $rest = @(); if ($args.Count -gt 1) { $rest = $args[1..($args.Count - 1)] }
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $exe @rest *> $null
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    return ($code -eq 0)
}
function Capture-Output {
    $exe = $args[0]; $rest = @(); if ($args.Count -gt 1) { $rest = $args[1..($args.Count - 1)] }
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $out = (& $exe @rest 2>&1 | Out-String)
    $ErrorActionPreference = $old
    return $out
}

function Assert-Docker {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Fail "Docker is not installed. Install Docker Desktop: https://www.docker.com/products/docker-desktop/" }
    if (-not (Quiet docker info)) { Fail "Docker Desktop is not running. Start it, wait for 'Engine running', then retry." }
    if (-not (Quiet docker compose version)) { Fail "'docker compose' (v2) not found. Update Docker Desktop." }
}
function Assert-Running {
    foreach ($c in 'ryu-controller', 'node1', 'node2') {
        $state = Capture-Output docker inspect -f '{{.State.Running}}' $c
        if ($state.Trim() -ne 'true') { Fail "Container $c is not running. Run: .\sdn setup" }
    }
}
function Fw { return (Invoke-Native docker exec ryu-controller python /tools/fwctl.py @args) }

function Wait-Switches([int]$timeout = 90) {
    Info "Waiting for node1 and node2 to connect to Ryu (OpenFlow)..."
    for ($i = 0; $i -lt $timeout; $i += 3) {
        $out = Capture-Output docker exec ryu-controller python /tools/fwctl.py switches
        if ($out -match '\[1, 2\]') { Ok "Both switches connected (DPID 1 and 2)"; return $true }
        Start-Sleep -Seconds 3
    }
    Warn "Switches not connected after $timeout s. Try: .\sdn logs"; return $false
}
function Test-Ping([string]$from = 'node1', [string]$to = $C.NODE2_OVERLAY_IP, [int]$count = 2) {
    return (Quiet docker exec $from ping -c $count -W 2 $to)
}
function Wait-Ping([int]$timeout = 40) {
    Info "Waiting for the VXLAN tunnel (ping $($C.NODE1_OVERLAY_IP) -> $($C.NODE2_OVERLAY_IP))..."
    for ($i = 0; $i -lt $timeout; $i += 4) {
        if (Test-Ping -count 1) { Ok "Ping through VXLAN works"; return $true }
        Start-Sleep -Seconds 4
    }
    Warn "No ping after $timeout s. Try: .\sdn status"; return $false
}

# ---------------------------------------------------------------- commands
function Show-Help {
@"

  SDN lab - Ryu + Open vSwitch + VXLAN          usage:  .\sdn <command> [options]

  LIFECYCLE
    setup                 check Docker, create .env, build, start, wait until ready
    up | down             start / stop the containers
    reset                 remove firewall rules, rebuild and restart (applies .env changes)
    clean [--yes]         stop and delete containers, network and local images
    config                show the active configuration (.env + defaults)

  CHECKS
    status                containers, OpenFlow connections, tunnel, firewall rules
    test                  Bronze / Silver / Gold validation (exit code 0 = all passed)
    ping [node]           continuous ping through the tunnel (node1 by default)

  FIREWALL  (rules are pushed to OVS through the Ryu REST API)
    block   PROTO [--src IP] [--dst IP] [--port N] [--switch DPID|all]
    unblock PROTO [same options as block]
    rules                 list firewall rules and their hit counters
    flush                 remove every firewall rule
    flows [--switch N]    full OpenFlow table
      PROTO = icmp | tcp | udp | ip

  DIAGNOSTIC
    logs [service]        last 100 log lines (ryu-controller, node1, node2)
    capture vxlan|openflow [seconds]   save a .pcap in .\captures for Wireshark

  EXAMPLES
    .\sdn setup
    .\sdn block icmp --src $($C.NODE1_OVERLAY_IP) --dst $($C.NODE2_OVERLAY_IP)
    .\sdn block tcp --dst $($C.NODE2_OVERLAY_IP) --port 22
    .\sdn rules
    .\sdn flush

"@ | Write-Host
}

function Do-Setup {
    Title "1/4 Prerequisites"
    Assert-Docker; Ok "Docker Desktop is running"
    if (-not (Test-Path (Join-Path $Root '.env'))) {
        Copy-Item (Join-Path $Root '.env.example') (Join-Path $Root '.env')
        Ok "Created .env from .env.example (edit it to change IPs, VNI, ports)"
        $script:C = Get-Config
    } else { Ok ".env found" }

    Title "2/4 Build and start"
    if ((Invoke-Native docker compose up --build -d) -ne 0) { Fail "docker compose failed (see the messages above)" }
    Ok "Containers started"

    Title "3/4 OpenFlow + VXLAN"
    $sw = Wait-Switches
    $pg = Wait-Ping

    Title "4/4 Ready"
    if ($sw -and $pg) { Ok "Lab ready" } else { Warn "Lab started but not fully ready - see .\sdn status" }
    Write-Host ""
    Write-Host "  Ryu REST API : http://$($C.REST_BIND):$($C.REST_PORT)/stats/switches"
    Write-Host "  Next steps   : .\sdn test      (full validation)"
    Write-Host "                 .\sdn ping      (terminal 1)   +   .\sdn block icmp   (terminal 2)"
    Write-Host "                 scripts\windows\demo-start.bat   (2-terminal demo)"
}

function Do-Status {
    Assert-Docker
    Title "Containers"
    Invoke-Native docker compose ps | Out-Null
    Title "OpenFlow connections"
    foreach ($n in 'node1', 'node2') {
        $show = Capture-Output docker exec $n ovs-vsctl show
        if ($show -match 'is_connected: true') { Ok "$n connected to Ryu" } else { Warn "$n NOT connected to Ryu" }
        if ($show -match 'vxlan0') { Ok "$n has vxlan0 on br-int" } else { Warn "$n has no vxlan0 port" }
    }
    Fw switches | Out-Null
    Title "Overlay (VNI $($C.VXLAN_VNI))"
    if (Test-Ping -count 1) { Ok "node1 ($($C.NODE1_OVERLAY_IP)) -> node2 ($($C.NODE2_OVERLAY_IP)) : ping OK" }
    else { Warn "node1 -> node2 : no ping reply (blocked by a firewall rule, or tunnel down)" }
    Title "Firewall rules"
    Fw rules | Out-Null
}

function Do-Test {
    Assert-Docker; Assert-Running
    $n1 = $C.NODE1_OVERLAY_IP; $n2 = $C.NODE2_OVERLAY_IP; $failed = 0
    Fw flush | Out-Null

    Title "BRONZE - OVS <-> Ryu over OpenFlow 1.3"
    foreach ($n in 'node1', 'node2') {
        if ((Capture-Output docker exec $n ovs-vsctl show) -match 'is_connected: true') { Ok "$n connected" } else { Warn "$n NOT connected"; $failed++ }
    }
    if ((Capture-Output docker exec ryu-controller python /tools/fwctl.py switches) -match '\[1, 2\]') { Ok "REST API lists switches [1, 2]" } else { Warn "REST API does not list both switches"; $failed++ }

    Title "SILVER - VXLAN tunnel"
    foreach ($n in 'node1', 'node2') {
        if ((Capture-Output docker exec $n ovs-vsctl show) -match 'vxlan0') { Ok "vxlan0 attached on $n" } else { Warn "vxlan0 missing on $n"; $failed++ }
    }
    if (Test-Ping) { Ok "ping $n1 -> $n2 through VXLAN" } else { Warn "ping $n1 -> $n2 failed"; $failed++ }

    Title "GOLD - dynamic firewall through the REST API"
    Fw block icmp --src $n1 --dst $n2 --switch 1 | Out-Null
    Start-Sleep -Seconds 2
    if (-not (Test-Ping)) { Ok "ICMP blocked live (rule installed, no restart)" } else { Warn "ping still passes - rule not applied"; $failed++ }
    if ((Capture-Output docker exec node1 ovs-ofctl -O OpenFlow13 dump-flows br-int) -match 'priority=' + $C.FW_PRIORITY) { Ok "DROP rule visible in the OVS flow table" } else { Warn "DROP rule not found in OVS"; $failed++ }
    Fw unblock icmp --src $n1 --dst $n2 --switch 1 | Out-Null
    Start-Sleep -Seconds 2
    if (Test-Ping) { Ok "ICMP unblocked live - ping is back" } else { Warn "ping did not come back after unblock"; $failed++ }

    Title "RESULT"
    if ($failed -eq 0) { Ok "Bronze, Silver and Gold levels validated"; exit 0 }
    Fail "$failed check(s) failed - run .\sdn status and .\sdn logs"
}

function Do-Capture {
    Assert-Docker; Assert-Running
    $mode = if ($Rest.Count -ge 1) { $Rest[0] } else { 'vxlan' }
    $sec = if ($Rest.Count -ge 2) { [int]$Rest[1] } else { 15 }
    $dir = Join-Path $Root 'captures'; New-Item -ItemType Directory -Force $dir | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $file = "$mode-$stamp.pcap"
    switch ($mode) {
        'vxlan' {
            $filter = "udp port $($C.VXLAN_PORT)"
            Invoke-Native docker exec -d node1 ping -c $sec $C.NODE2_OVERLAY_IP | Out-Null
        }
        'openflow' {
            $filter = 'tcp port 6653'
            # reconnect the switch (Hello/Features) then add/remove a rule (Flow-Mod)
            Invoke-Native docker exec -d node1 sh -c "sleep 2; ovs-vsctl del-controller br-int; sleep 1; ovs-vsctl set-controller br-int tcp:$($C.RYU_IP):6653; sleep 2; ping -c 3 $($C.NODE2_OVERLAY_IP)" | Out-Null
            Invoke-Native docker exec -d ryu-controller sh -c "sleep 8; python /tools/fwctl.py block icmp --switch 1; sleep 2; python /tools/fwctl.py unblock icmp --switch 1" | Out-Null
        }
        default { Fail "Usage: .\sdn capture vxlan|openflow [seconds]" }
    }
    Info "Capturing '$filter' on node1/eth0 for $sec s..."
    Invoke-Native docker exec node1 timeout $sec tcpdump -i eth0 -nn -U -w /tmp/capture.pcap $filter | Out-Null
    Invoke-Native docker cp node1:/tmp/capture.pcap (Join-Path $dir $file) | Out-Null
    Ok "Saved captures\$file  - open it in Wireshark (filter: $(if ($mode -eq 'vxlan') { 'vxlan' } else { 'openflow_v4' }))"
}

function Do-Reset {
    Assert-Docker
    Info "Removing firewall rules..."
    if (Quiet docker inspect ryu-controller) { Fw flush | Out-Null }
    Info "Rebuilding and recreating containers with the current .env..."
    if ((Invoke-Native docker compose up --build -d --force-recreate) -ne 0) { Fail "docker compose failed" }
    $null = Wait-Switches; $null = Wait-Ping
}

function Do-Clean {
    if ($Rest -notcontains '--yes') {
        $a = Read-Host "Delete the lab containers, network and images? (y/N)"
        if ($a -ne 'y') { Info "Cancelled"; return }
    }
    Assert-Docker
    Invoke-Native docker compose down --rmi local --remove-orphans | Out-Null
    Ok "Lab removed (your files, .env and captures are kept)"
}

# ---------------------------------------------------------------- dispatch
switch ($Command.ToLower()) {
    'help'     { Show-Help }
    'setup'    { Do-Setup }
    'up'       { Assert-Docker; Invoke-Native docker compose up -d | Out-Null; $null = Wait-Switches }
    'down'     { Assert-Docker; Invoke-Native docker compose down | Out-Null }
    'status'   { Do-Status }
    'test'     { Do-Test }
    'ping'     { Assert-Running; $n = if ($Rest.Count -ge 1) { $Rest[0] } else { 'node1' }
                 $dst = if ($n -eq 'node2') { $C.NODE1_OVERLAY_IP } else { $C.NODE2_OVERLAY_IP }
                 Write-Host "Continuous ping $n -> $dst over VXLAN (Ctrl+C to stop)" -ForegroundColor Green
                 & docker exec -it $n ping $dst }
    { $_ -in 'block', 'unblock', 'rules', 'flush', 'flows', 'switches' } {
                 Assert-Running; exit (Fw $Command @Rest) }
    'logs'     { $svc = @(); if ($Rest.Count -ge 1) { $svc = @($Rest[0]) }
                 Invoke-Native docker compose logs --tail 100 @svc | Out-Null }
    'capture'  { Do-Capture }
    'reset'    { Do-Reset }
    'clean'    { Do-Clean }
    'config'   { Title "Active configuration"; $C.GetEnumerator() | ForEach-Object { "  {0,-18} {1}" -f $_.Key, $_.Value } | Write-Host }
    default    { Warn "Unknown command '$Command'"; Show-Help; exit 1 }
}
