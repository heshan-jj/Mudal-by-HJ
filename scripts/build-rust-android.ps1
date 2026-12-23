param(
    [string[]]$Targets = @("arm64-v8a", "armeabi-v7a", "x86_64"),
    [switch]$Debug
)

$ErrorActionPreference = "Stop"

if (-not $env:ANDROID_NDK_HOME) {
    $ndkRoot = Join-Path $env:LOCALAPPDATA "Android\Sdk\ndk"
    $preferred = Join-Path $ndkRoot "28.2.13676358"
    if (Test-Path $preferred) {
        $env:ANDROID_NDK_HOME = $preferred
    } elseif (Test-Path $ndkRoot) {
        $latest = Get-ChildItem -Directory $ndkRoot | Sort-Object Name -Descending | Select-Object -First 1
        if ($latest) {
            $env:ANDROID_NDK_HOME = $latest.FullName
        }
    }
}

if (-not $env:ANDROID_NDK_HOME -or -not (Test-Path $env:ANDROID_NDK_HOME)) {
    throw "ANDROID_NDK_HOME is not set and no NDK was found under $env:LOCALAPPDATA\Android\Sdk\ndk."
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$rustDir = Join-Path $repoRoot "rust"
$outDir = Join-Path $repoRoot "android\app\src\main\jniLibs"

$ndkArgs = @("ndk")
foreach ($target in $Targets) {
    $ndkArgs += @("-t", $target)
}
$ndkArgs += @("-o", $outDir, "build")
if (-not $Debug) {
    $ndkArgs += "--release"
}

Write-Host "Using ANDROID_NDK_HOME=$($env:ANDROID_NDK_HOME)"
Write-Host "Running in ${rustDir}: cargo $($ndkArgs -join ' ')"
Push-Location $rustDir
try {
    & cargo @ndkArgs
    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }
} finally {
    Pop-Location
}
