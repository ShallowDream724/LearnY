param(
    [Parameter(Mandatory = $true)][ValidatePattern('^\d+\.\d+\.\d+(-[A-Za-z0-9.-]+)?$')][string]$Version,
    [Parameter(Mandatory = $true)][ValidateRange(1, 2147483647)][int]$BuildNumber,
    [Parameter(Mandatory = $true)][string]$AaptPath,
    [switch]$Arm64Only
)

# Package already-built production targets; never rebuild, delete or overwrite
# an earlier distribution. Check both embedded versions before copying either.
$ErrorActionPreference = 'Stop'
$projectDirectory = Split-Path -Parent $PSScriptRoot
$releaseDirectory = Join-Path $projectDirectory "dist/releases/v$Version-build$BuildNumber"
$portableDirectory = Join-Path $releaseDirectory 'LearnY-Windows-x64'
$windowsBuild = Join-Path $projectDirectory 'build/windows/x64/runner/Release'
$apkSource = if ($Arm64Only) { 'app-arm64-v8a-release.apk' } else { 'app-release.apk' }
$apkSuffix = if ($Arm64Only) { 'arm64-v8a' } else { 'android' }
$androidBuild = Join-Path $projectDirectory "build/app/outputs/flutter-apk/$apkSource"
$exe = Join-Path $windowsBuild 'learn_y.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw 'Missing Windows executable' }
if (-not (Test-Path -LiteralPath $androidBuild)) { throw 'Missing Android APK' }
$windowsVersion = (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion
if ($windowsVersion -ne "$Version+$BuildNumber") { throw "Unexpected Windows version: $windowsVersion" }
$apkInfo = & $AaptPath dump badging $androidBuild
if ($LASTEXITCODE -ne 0) { throw 'Cannot read APK version' }
$packageLine = $apkInfo | Select-String '^package:'
if ($packageLine -notmatch "name='com\.learny\.learn_y'" -or
    $packageLine -notmatch "versionCode='$BuildNumber'" -or
    $packageLine -notmatch ("versionName='" + [regex]::Escape($Version) + "'")) {
    throw "Unexpected APK version: $packageLine"
}
if ($Arm64Only -and -not ($apkInfo -match "^native-code:\s*'arm64-v8a'\s*$")) {
    throw 'Expected only arm64-v8a native code'
}
foreach ($relative in @('flutter_windows.dll', 'pdfium.dll', 'unrar.dll', 'data/app.so', 'data/icudtl.dat',
    'data/flutter_assets/shaders/glass_light.frag', 'data/flutter_assets/shaders/glass_refraction.frag',
    'data/flutter_assets/shaders/reading_blur.frag')) {
    if (-not (Test-Path -LiteralPath (Join-Path $windowsBuild $relative))) { throw "Missing runtime asset: $relative" }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$apkArchive = [System.IO.Compression.ZipFile]::OpenRead($androidBuild)
try {
    if ($null -eq $apkArchive.GetEntry('lib/arm64-v8a/libunrar.so')) {
        throw 'Missing Android ARM64 UnRAR runtime'
    }
    foreach ($shader in @('glass_light.frag', 'glass_refraction.frag', 'reading_blur.frag')) {
        if ($null -eq $apkArchive.GetEntry("assets/flutter_assets/shaders/$shader")) {
            throw "Missing APK shader: $shader"
        }
    }
} finally { $apkArchive.Dispose() }
if (Test-Path -LiteralPath $releaseDirectory) { throw "Release output already exists: $releaseDirectory" }
New-Item -ItemType Directory -Path $portableDirectory | Out-Null
Get-ChildItem -LiteralPath $windowsBuild -Force | Copy-Item -Destination $portableDirectory -Recurse
$apkPath = Join-Path $releaseDirectory "LearnY-$Version-$apkSuffix.apk"
Copy-Item -LiteralPath $androidBuild -Destination $apkPath
$zipPath = Join-Path $releaseDirectory "LearnY-$Version-windows-x64-portable.zip"
[System.IO.Compression.ZipFile]::CreateFromDirectory($portableDirectory, $zipPath,
    [System.IO.Compression.CompressionLevel]::Optimal, $false)
$hashes = Get-FileHash -Algorithm SHA256 -LiteralPath $apkPath, $zipPath
$checksumLines = $hashes | ForEach-Object { '{0}  {1}' -f $_.Hash.ToLowerInvariant(), (Split-Path -Leaf $_.Path) }
[System.IO.File]::WriteAllText((Join-Path $releaseDirectory 'SHA256SUMS.txt'),
    ([string]::Join("`n", $checksumLines) + "`n"), [System.Text.UTF8Encoding]::new($false))
$hashes | Select-Object Path, Hash | Format-List
Write-Output "Windows: $windowsVersion"
Write-Output $packageLine
