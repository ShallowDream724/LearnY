$ErrorActionPreference = 'Stop'

$toolDirectory = Get-Item -LiteralPath $PSScriptRoot
for ($ancestor = $toolDirectory; $null -ne $ancestor; $ancestor = $ancestor.Parent) {
    if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'The diagnostics workspace must be a regular directory.'
    }
}
$workspace = $toolDirectory.Parent.Parent.FullName
$executable = Join-Path $workspace 'build\windows\x64\runner\Debug\learn_y.exe'
$executableBytes = [IO.File]::ReadAllBytes($executable)
$runnerIdentity = 'ShallowDream724.LearnY.SchoolDiagnostic'
if (-not [Text.Encoding]::Unicode.GetString($executableBytes).Contains($runnerIdentity)) {
    throw 'Build the dedicated Debug target tool/auth_diag/live_school_app.dart before launching.'
}

foreach ($variable in @('WEBVIEW2_BROWSER_EXECUTABLE_FOLDER', 'WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', 'WEBVIEW2_WAIT_FOR_SCRIPT_DEBUGGER', 'WEBVIEW2_PIPE_FOR_SCRIPT_DEBUGGER')) {
    if ([Environment]::GetEnvironmentVariable($variable, 'Process')) {
        throw 'A WebView2 process override would affect this private check.'
    }
}

$profileName = '.live-school-' + [Guid]::NewGuid().ToString('N')
$runDirectory = New-Item -ItemType Directory -Path (Join-Path $toolDirectory.FullName $profileName)
$profile = New-Item -ItemType Directory -Path (Join-Path $runDirectory.FullName 'profile')
$reportPath = Join-Path $runDirectory.FullName 'report.jsonl'
[IO.File]::WriteAllText($reportPath, '')
$oldProfile = $env:LEARNY_SCHOOL_CHECK_PROFILE
$oldReport = $env:LEARNY_SCHOOL_CHECK_REPORT
$oldWebViewData = $env:WEBVIEW2_USER_DATA_FOLDER

function Publish-SchoolReport {
    $lines = @(Get-Content -LiteralPath $reportPath -Encoding UTF8)
    for (; $script:publishedReportCount -lt $lines.Count; ++$script:publishedReportCount) {
        $line = $lines[$script:publishedReportCount]
        try { $record = ConvertFrom-Json -InputObject $line -ErrorAction Stop }
        catch { break }
        if ($record.stage -match '^[A-Za-z][A-Za-z0-9]*$' -and $record.status -match '^[A-Za-z][A-Za-z0-9]*$') {
            Write-Output $line
        }
    }
}

try {
    $env:LEARNY_SCHOOL_CHECK_PROFILE = $profile.FullName
    $env:LEARNY_SCHOOL_CHECK_REPORT = $reportPath
    $env:WEBVIEW2_USER_DATA_FOLDER = $profile.FullName
    $script:publishedReportCount = 0
    $process = Start-Process -FilePath $executable -WorkingDirectory $workspace -PassThru
    while (-not $process.HasExited) {
        Publish-SchoolReport
        Start-Sleep -Milliseconds 400
    }
    Publish-SchoolReport
    $exitCode = $process.ExitCode
} finally {
    $env:LEARNY_SCHOOL_CHECK_PROFILE = $oldProfile
    $env:LEARNY_SCHOOL_CHECK_REPORT = $oldReport
    $env:WEBVIEW2_USER_DATA_FOLDER = $oldWebViewData
    for ($attempt = 0; $attempt -lt 8; ++$attempt) {
        if (-not (Test-Path -LiteralPath $runDirectory.FullName)) { break }
        $verifiedTarget = Get-Item -LiteralPath $runDirectory.FullName
        if ($verifiedTarget.Parent.FullName -ne $toolDirectory.FullName -or $verifiedTarget.Name -ne $profileName) {
            throw 'The temporary profile path changed.'
        }
        $pending = [Collections.Generic.Stack[IO.FileSystemInfo]]::new()
        $pending.Push($verifiedTarget)
        while ($pending.Count -gt 0) {
            $entry = $pending.Pop()
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw 'The temporary profile contains a reparse point. Automatic cleanup stopped.'
            }
            if ($entry -is [IO.DirectoryInfo]) {
                foreach ($child in (Get-ChildItem -LiteralPath $entry.FullName -Force)) {
                    $pending.Push($child)
                }
            }
        }
        try {
            Remove-Item -LiteralPath $verifiedTarget.FullName -Recurse -Force
            break
        } catch {
            if ($attempt -eq 7) { throw 'Windows still holds the temporary diagnostic profile.' }
            Start-Sleep -Milliseconds 500
        }
    }
}
exit $exitCode
