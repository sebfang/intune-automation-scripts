<#
.SYNOPSIS
    Read-only check of DNS, TCP, UDP and TLS connectivity from a Windows device to key Intune endpoints.

.DESCRIPTION
    Tests a representative set of hostnames from Microsoft's "Network endpoints for
    Microsoft Intune" article, covering:
      - Intune core service and enrolment
      - Microsoft Entra ID authentication and device registration
      - Windows Push Notification Services (WNS)
      - Delivery Optimisation
      - Windows Autopilot dependencies (including NTP on UDP 123 and TPM vendor endpoints)
      - Optionally, tenant-region endpoints for the Intune Management Extension (PowerShell
        scripts and Win32 apps) and Microsoft Azure Attestation (MAA)

    For each endpoint it checks:
      DNS  - the name resolves
      TCP  - an outbound connection opens on each documented port (80 and/or 443)
      UDP  - for time.windows.com, an SNTP request on UDP 123 receives a reply
      TLS  - for endpoints where SSL inspection is not supported, the certificate issuer is
             reported; an unexpected issuer is flagged 'Review' as possible SSL inspection

    It also displays the WinHTTP proxy configuration ('netsh winhttp show proxy').

    The script is read-only: it changes no system, proxy or firewall settings, and sends no
    application data beyond a TLS handshake and a single SNTP time request.

    Wildcard entries (for example *.manage.microsoft.com) cannot be tested directly, so this is
    a quick indicator, not a full validation. For Azure Front Door IP validation use
    Microsoft's Test-IntuneAFDConnectivity.ps1; for device registration in SYSTEM context use
    Microsoft's TestDeviceRegConnectivity sample.

    References:
      https://learn.microsoft.com/intune/fundamentals/endpoints
      https://learn.microsoft.com/samples/azure-samples/testdeviceregconnectivity/testdeviceregconnectivity/

.PARAMETER Region
    Optional Intune tenant region: NorthAmerica, Europe or AsiaPacific. Adds the region's
    IME (scripts and Win32 apps) and MAA endpoints. Find it in the Intune admin centre under
    Tenant administration > Tenant details > Tenant location.

.PARAMETER ExportCsv
    Optional path for a CSV copy of the results.

.PARAMETER TimeoutMs
    Timeout per network test in milliseconds. Default: 3000.

.PARAMETER SkipTls
    Skip the TLS certificate issuer checks.

.EXAMPLE
    .\Test-IntuneNetworkEndpoints.ps1

.EXAMPLE
    .\Test-IntuneNetworkEndpoints.ps1 -Region Europe -ExportCsv .\IntuneNetworkTest.csv

.NOTES
    Results in the logged-on user's context can differ from SYSTEM context, which is what
    enrolment and the Intune Management Extension use.
#>

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'TimeoutMs is used inside helper functions; certificate callback parameters are required by the delegate signature.')]
[CmdletBinding()]
param (
    [ValidateSet('NorthAmerica', 'Europe', 'AsiaPacific')]
    [string]$Region,

    [string]$ExportCsv,

    [ValidateRange(500, 30000)]
    [int]$TimeoutMs = 3000,

    [switch]$SkipTls
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# --- Endpoint definitions (ID = row in Microsoft's Intune endpoints article) -----------------
# NoInspection = Microsoft states SSL inspection is not supported for this endpoint.
function Get-EndpointDefinition {
    param ([string]$Category, [string]$HostName, [int[]]$Tcp = @(), [int[]]$Udp = @(), [string]$Ref, [bool]$NoInspection = $false)
    [PSCustomObject]@{ Category = $Category; HostName = $HostName; Tcp = $Tcp; Udp = $Udp; Ref = $Ref; NoInspection = $NoInspection }
}

$endpoints = @(
    Get-EndpointDefinition 'Intune core'         'manage.microsoft.com'                         -Tcp 80, 443 -Ref 'ID 163' -NoInspection $true
    Get-EndpointDefinition 'Intune core'         'EnterpriseEnrollment.manage.microsoft.com'    -Tcp 80, 443 -Ref 'ID 163' -NoInspection $true
    Get-EndpointDefinition 'Intune core'         'graph.microsoft.com'                          -Tcp 443     -Ref 'Access for managed devices'
    Get-EndpointDefinition 'Intune core'         'go.microsoft.com'                             -Tcp 80, 443 -Ref 'ID 190'
    Get-EndpointDefinition 'Entra ID'            'login.microsoftonline.com'                    -Tcp 80, 443 -Ref 'ID 56'
    Get-EndpointDefinition 'Entra ID'            'device.login.microsoftonline.com'             -Tcp 443     -Ref 'TestDeviceRegConnectivity'
    Get-EndpointDefinition 'Entra ID'            'login.live.com'                               -Tcp 443     -Ref 'ID 97'
    Get-EndpointDefinition 'Device registration' 'enterpriseregistration.windows.net'           -Tcp 80, 443 -Ref 'ID 59'
    Get-EndpointDefinition 'Device registration' 'certauth.enterpriseregistration.windows.net'  -Tcp 80, 443 -Ref 'ID 59'
    Get-EndpointDefinition 'WNS'                 'sin.notify.windows.com'                       -Tcp 443     -Ref 'ID 171'
    Get-EndpointDefinition 'WNS'                 'sinwns1011421.wns.windows.com'                -Tcp 443     -Ref 'ID 171'
    Get-EndpointDefinition 'Delivery Optimisation' 'dl.delivery.mp.microsoft.com'              -Tcp 80, 443 -Ref 'ID 172'
    Get-EndpointDefinition 'Delivery Optimisation' 'tsfe.trafficshaping.dsp.mp.microsoft.com'  -Tcp 80, 443 -Ref 'ID 164'
    Get-EndpointDefinition 'Autopilot'           'time.windows.com'                             -Udp 123     -Ref 'ID 165'
    Get-EndpointDefinition 'Autopilot'           'adl.windows.com'                              -Tcp 80, 443 -Ref 'ID 164'
    Get-EndpointDefinition 'Autopilot'           'clientconfig.passport.net'                    -Tcp 443     -Ref 'ID 169'
    Get-EndpointDefinition 'Autopilot TPM'       'ekop.intel.com'                               -Tcp 443     -Ref 'ID 173 (Intel TPM)'
    Get-EndpointDefinition 'Autopilot TPM'       'ekcert.spserv.microsoft.com'                  -Tcp 443     -Ref 'ID 173'
    Get-EndpointDefinition 'Autopilot TPM'       'ftpm.amd.com'                                 -Tcp 443     -Ref 'ID 173 (AMD fTPM)'
)

$regionData = @{
    NorthAmerica = @{ Ime = 'imeswda'; Maa = @('intunemaape1.eus.attest.azure.net', 'intunemaape2.eus2.attest.azure.net', 'intunemaape3.cus.attest.azure.net', 'intunemaape4.wus.attest.azure.net', 'intunemaape5.scus.attest.azure.net', 'intunemaape6.ncus.attest.azure.net') }
    Europe       = @{ Ime = 'imeswdb'; Maa = @('intunemaape7.neu.attest.azure.net', 'intunemaape8.neu.attest.azure.net', 'intunemaape9.neu.attest.azure.net', 'intunemaape10.weu.attest.azure.net', 'intunemaape11.weu.attest.azure.net', 'intunemaape12.weu.attest.azure.net') }
    AsiaPacific  = @{ Ime = 'imeswdc'; Maa = @('intunemaape13.jpe.attest.azure.net', 'intunemaape17.jpe.attest.azure.net', 'intunemaape18.jpe.attest.azure.net', 'intunemaape19.jpe.attest.azure.net') }
}

if ($Region) {
    foreach ($suffix in 'primary', 'secondary', 'hotfix') {
        $endpoints += Get-EndpointDefinition "IME ($Region)" ("{0}-afd-{1}.manage.microsoft.com" -f $regionData[$Region].Ime, $suffix) -Tcp 443 -Ref 'Scripts and Win32 apps' -NoInspection $true
    }
    foreach ($maaHost in $regionData[$Region].Maa) {
        $endpoints += Get-EndpointDefinition "MAA ($Region)" $maaHost -Tcp 443 -Ref 'Microsoft Azure Attestation' -NoInspection $true
    }
}

# --- Test helpers ---------------------------------------------------------------------------
function Test-DnsResolution {
    param ([string]$HostName)
    try {
        $ips = @(Resolve-DnsName -Name $HostName -DnsOnly -ErrorAction Stop |
            Where-Object { $_.PSObject.Properties['IPAddress'] } | Select-Object -ExpandProperty IPAddress -Unique)
        if ($ips.Count -gt 0) { return @{ Ok = $true; Detail = ($ips | Select-Object -First 3) -join ', ' } }
        return @{ Ok = $false; Detail = 'No A/AAAA records returned' }
    }
    catch { return @{ Ok = $false; Detail = $_.Exception.Message } }
}

function Test-Tcp {
    param ([string]$HostName, [int]$Port)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync($HostName, $Port)
        if ($task.Wait($TimeoutMs) -and $client.Connected) { return @{ Ok = $true; Detail = 'Connected' } }
        return @{ Ok = $false; Detail = "No connection within $TimeoutMs ms" }
    }
    catch { return @{ Ok = $false; Detail = $_.Exception.GetBaseException().Message } }
    finally { $client.Dispose() }
}

function Test-Ntp {
    param ([string]$HostName)
    $udp = New-Object System.Net.Sockets.UdpClient
    try {
        $udp.Client.ReceiveTimeout = $TimeoutMs
        $request = New-Object byte[] 48
        $request[0] = 0x1B   # SNTP client request (LI=0, VN=3, Mode=3)
        [void]$udp.Send($request, $request.Length, $HostName, 123)
        $remote = New-Object System.Net.IPEndPoint ([System.Net.IPAddress]::Any, 0)
        $reply = $udp.Receive([ref]$remote)
        if ($reply.Length -ge 48) { return @{ Ok = $true; Detail = "SNTP reply from $($remote.Address)" } }
        return @{ Ok = $false; Detail = 'Unexpected SNTP reply' }
    }
    catch { return @{ Ok = $false; Detail = "No SNTP reply: $($_.Exception.GetBaseException().Message)" } }
    finally { $udp.Dispose() }
}

function Test-TlsIssuer {
    # Performs a TLS handshake only, then reports the server certificate issuer
    param ([string]$HostName)
    $client = New-Object System.Net.Sockets.TcpClient
    $ssl = $null
    try {
        $client.SendTimeout = $TimeoutMs
        $client.ReceiveTimeout = $TimeoutMs
        if (-not $client.ConnectAsync($HostName, 443).Wait($TimeoutMs)) { return @{ Result = 'Fail'; Detail = 'TCP 443 timed out' } }

        $script:tlsErrors = 'None'
        $callback = [System.Net.Security.RemoteCertificateValidationCallback] {
            param ($s, $certificate, $chain, $errors)
            $script:tlsErrors = "$errors"
            return $true   # accept so the issuer can be inspected; trust is evaluated below
        }
        $ssl = New-Object System.Net.Security.SslStream ($client.GetStream(), $false, $callback)
        $ssl.AuthenticateAsClient($HostName)

        $cert   = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $ssl.RemoteCertificate
        $issuer = $cert.Issuer

        if ($script:tlsErrors -ne 'None') {
            return @{ Result = 'Fail'; Detail = "Certificate not trusted ($($script:tlsErrors)). Issuer: $issuer" }
        }
        if ($issuer -match 'Microsoft|DigiCert') {
            return @{ Result = 'Pass'; Detail = "Issuer: $issuer" }
        }
        return @{ Result = 'Review'; Detail = "Unexpected issuer - possible SSL inspection: $issuer" }
    }
    catch { return @{ Result = 'Fail'; Detail = "TLS handshake failed: $($_.Exception.GetBaseException().Message)" } }
    finally {
        if ($ssl) { $ssl.Dispose() }
        $client.Dispose()
    }
}

# --- Main -----------------------------------------------------------------------------------
try {
    $results = [System.Collections.Generic.List[object]]::new()
    function Add-Result ($Endpoint, $Test, $Port, $Result, $Detail) {
        $results.Add([PSCustomObject]@{
            Category = $Endpoint.Category; Endpoint = $Endpoint.HostName; Test = $Test; Port = $Port
            Result = $Result; Detail = $Detail; Reference = $Endpoint.Ref
        })
    }

    Write-Host ''
    Write-Host '=== WinHTTP proxy configuration ===' -ForegroundColor Cyan
    $proxyText = (& netsh.exe winhttp show proxy) -join [Environment]::NewLine
    Write-Host $proxyText.Trim()
    $proxyInUse = $proxyText -notmatch 'Direct access \(no proxy server\)'

    Write-Host ''
    Write-Host ("Testing {0} endpoints{1}..." -f $endpoints.Count, $(if ($Region) { " (region: $Region)" } else { '' })) -ForegroundColor Cyan

    foreach ($ep in $endpoints) {
        Write-Verbose "Testing $($ep.HostName)"
        $dns = Test-DnsResolution -HostName $ep.HostName
        Add-Result $ep 'DNS' '' $(if ($dns.Ok) { 'Pass' } else { 'Fail' }) $dns.Detail

        foreach ($port in $ep.Tcp) {
            if (-not $dns.Ok) { Add-Result $ep 'TCP' $port 'Skipped' 'DNS failed'; continue }
            $tcp = Test-Tcp -HostName $ep.HostName -Port $port
            Add-Result $ep 'TCP' $port $(if ($tcp.Ok) { 'Pass' } else { 'Fail' }) $tcp.Detail
        }

        foreach ($port in $ep.Udp) {
            if (-not $dns.Ok) { Add-Result $ep 'UDP' $port 'Skipped' 'DNS failed'; continue }
            $ntp = Test-Ntp -HostName $ep.HostName
            Add-Result $ep 'UDP' $port $(if ($ntp.Ok) { 'Pass' } else { 'Fail' }) $ntp.Detail
        }

        if ($ep.NoInspection -and -not $SkipTls -and $dns.Ok) {
            $tls = Test-TlsIssuer -HostName $ep.HostName
            Add-Result $ep 'TLS' 443 $tls.Result $tls.Detail
        }
    }

    # --- Report ---
    Write-Host ''
    Write-Host '=== Results ===' -ForegroundColor Cyan
    $results | Format-Table -Property Result, Category, Endpoint, Test, Port, Detail -AutoSize -Wrap

    $pass   = @($results | Where-Object Result -eq 'Pass').Count
    $fail   = @($results | Where-Object Result -eq 'Fail').Count
    $review = @($results | Where-Object Result -eq 'Review').Count
    $skip   = @($results | Where-Object Result -eq 'Skipped').Count

    Write-Host ("Pass: {0}   Fail: {1}   Review: {2}   Skipped: {3}" -f $pass, $fail, $review, $skip) -ForegroundColor $(if ($fail -gt 0) { 'Red' } elseif ($review -gt 0) { 'Yellow' } else { 'Green' })
    if (-not $Region) { Write-Host 'Tip: add -Region to include your tenant-region IME and MAA endpoints.' -ForegroundColor Gray }
    Write-Host ''
    Write-Host 'Notes:' -ForegroundColor Cyan
    Write-Host ' - Microsoft does not support SSL traffic inspection for *.manage.microsoft.com, *.dm.microsoft.com,'
    Write-Host '   or the MAA/DHA attestation endpoints. Treat any TLS "Review" result as a priority.'
    if ($proxyInUse) {
        Write-Host ' - A WinHTTP proxy is configured. TCP tests connect directly, so failures can be expected if' -ForegroundColor Yellow
        Write-Host '   all traffic must go through the proxy; confirm with the proxy logs or the official tools.' -ForegroundColor Yellow
    }
    Write-Host ' - Wildcard entries cannot be tested directly. For Azure Front Door IP validation, run Microsoft''s'
    Write-Host '   Test-IntuneAFDConnectivity.ps1; for device registration as SYSTEM, run TestDeviceRegConnectivity.'

    if ($ExportCsv) {
        $folder = Split-Path -Path $ExportCsv -Parent
        if ($folder -and -not (Test-Path -Path $folder)) { New-Item -Path $folder -ItemType Directory -Force | Out-Null }
        $results | Export-Csv -Path $ExportCsv -NoTypeInformation -Encoding UTF8
        Write-Host ("CSV exported: {0}" -f (Resolve-Path -Path $ExportCsv)) -ForegroundColor Green
    }

    if ($fail -gt 0) { exit 2 }
}
catch {
    Write-Host "Endpoint test failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
