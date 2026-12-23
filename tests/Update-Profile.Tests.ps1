# Run in a fresh process: pwsh -NoProfile -File ./tests/Update-Profile.Tests.ps1
# Uses local servers and a disposable target. No internet access or changes to the caller's profile.
#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
function Assert-ProfileTest([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}

$folder = [IO.Directory]::CreateDirectory([IO.Path]::Combine([IO.Path]::GetTempPath(), "ctt-tests-$([guid]::NewGuid())")).FullName
try {
    $source = Join-Path (Split-Path $PSScriptRoot) 'Microsoft.PowerShell_profile.ps1'
    # Force non-interactive startup even in a terminal.
    $content = [IO.File]::ReadAllText($source).Replace('$isInteractiveShell = Test-InteractiveShell', '$isInteractiveShell = $false')
    $testProfile = Join-Path $folder 'Microsoft.PowerShell_profile.ps1'
    [IO.File]::WriteAllText($testProfile, $content)
    . $testProfile
    $stamp = Join-Path $folder 'stamp'
    [IO.File]::WriteAllText($stamp, [datetime]::Today.AddDays(-7).ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture))

    $PROFILE = [pscustomobject]@{ CurrentUserCurrentHost = (Join-Path $folder 'target.ps1') }
    $target = $PROFILE.CurrentUserCurrentHost
    [IO.File]::WriteAllText($target, $content)
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start() # Accepts connections and never answers.
    $timeFilePath = $stamp
    $isInteractiveShell = $true
    # This script never becomes idle, so run the idle action immediately.
    function Register-EngineEvent($SourceIdentifier, $MaxTriggerCount, [switch]$SupportEvent, $Action) { & $Action }
    try {
        $repo_root = "http://127.0.0.1:$($listener.LocalEndpoint.Port)"
        $watch = [Diagnostics.Stopwatch]::StartNew()
        Invoke-ScheduledProfileUpdate
        Assert-ProfileTest ($watch.ElapsedMilliseconds -lt 3000) 'An unresponsive server blocked startup'
        $job = Get-Job -Name CTT-Update
        $connection = $listener.AcceptTcpClientAsync()
        Assert-ProfileTest ($connection.Wait(10000)) 'The worker did not connect to the server'
        Start-Sleep -Milliseconds 200
        Assert-ProfileTest ($job.State -eq 'Running') 'The worker should be waiting for the server'
        $watch.Restart()
        Stop-Job $job
        Assert-ProfileTest ($watch.ElapsedMilliseconds -lt 1500) 'The worker blocked the shell from closing'
        Remove-Job $job
        Assert-ProfileTest (![IO.File]::Exists("$target.update.lock")) 'The lock file was left behind'

        $watch.Restart()
        $result = Update-Profile -WarningAction SilentlyContinue
        Assert-ProfileTest (!$result -and $watch.Elapsed.TotalSeconds -lt 15) 'The manual update has no time limit'
        Assert-ProfileTest (Test-ProfileUpdateDue $stamp 7) 'A failed check must stay pending'
    } finally { $listener.Stop() }

    $web = [Net.HttpListener]::new()
    $port = Get-Random -Minimum 20000 -Maximum 40000
    $web.Prefixes.Add("http://127.0.0.1:$port/")
    $web.Start()
    try {
        $repo_root = "http://127.0.0.1:$port"
        # A relative date file belongs to the session's location, not to the process folder.
        Push-Location $folder
        try {
            $timeFilePath = 'stamp'
            Invoke-ScheduledProfileUpdate
        } finally { Pop-Location }
        $pending = $web.GetContextAsync()
        Assert-ProfileTest ($pending.Wait(10000)) 'The worker did not contact the server'
        $context = $pending.Result
        $bytes = [Text.Encoding]::UTF8.GetBytes($content + '# new version')
        $context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
        $context.Response.Close()
        $job = Get-Job -Name CTT-Update | Wait-Job -Timeout 10
        Assert-ProfileTest ($job.State -eq 'Completed') 'The background update did not finish'
        Remove-Job $job
    } finally { $web.Stop() }
    Assert-ProfileTest ([IO.File]::ReadAllText($target) -ceq ($content + '# new version')) 'The background update was not installed'
    Assert-ProfileTest ([IO.File]::ReadAllText("$target.bak") -ceq $content) 'The previous profile was not saved'
    Assert-ProfileTest (!(Test-ProfileUpdateDue $stamp 7)) 'A completed update must record the date'
    Assert-ProfileTest ([IO.File]::Exists("$target.updated")) 'The update notice was not created'
    $notice = Invoke-ScheduledProfileUpdate 6>&1 | Out-String
    Assert-ProfileTest ($notice -match 'Profile has been updated') 'The update notice was not shown'
    Assert-ProfileTest (![IO.File]::Exists("$target.updated")) 'The update notice was not cleared'
    Write-Host 'PASS: Update-Profile'
} finally {
    [IO.Directory]::Delete($folder, $true)
}
