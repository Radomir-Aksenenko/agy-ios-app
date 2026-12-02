param(
    [int]$Port = 8787,
    [switch]$Tunnel,
    [string]$Cwd = ""
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$exePath = Join-Path $scriptDir "agy-bridge.exe"

if (-not (Test-Path $exePath)) {
    Write-Host "Building agy-bridge.exe..."
    Push-Location $scriptDir
    try {
        go build -o $exePath .
    } finally {
        Pop-Location
    }
}

$argsList = @("-port", "$Port")
if ($Tunnel) { $argsList += "-tunnel" }
if ($Cwd -ne "") { $argsList += @("-cwd", $Cwd) }

& $exePath @argsList
