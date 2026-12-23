# Run in a fresh process: pwsh -NoProfile -File ./tests/Optimize-Profile.Tests.ps1
# No network, package installs or changes to the caller's profile.
#Requires -Version 7.0
$ErrorActionPreference = 'Stop'
function Assert-ProfileTest([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}

$folder = [IO.Directory]::CreateDirectory([IO.Path]::Combine([IO.Path]::GetTempPath(), "ctt-tests-$([guid]::NewGuid())")).FullName
try {
    $source = Join-Path (Split-Path $PSScriptRoot) 'Microsoft.PowerShell_profile.ps1'
    $testProfile = Join-Path $folder 'Microsoft.PowerShell_profile.ps1'
    $content = [IO.File]::ReadAllText($source)
    # Force non-interactive startup even in a terminal.
    $content = $content.Replace('$isInteractiveShell = Test-InteractiveShell', '$isInteractiveShell = $false')
    [IO.File]::WriteAllText($testProfile, $content)
    $custom = Join-Path $folder 'CTTcustom.ps1'
    $customText = '$EDITOR_Override = "my-test-editor"'
    [IO.File]::WriteAllText($custom, $customText)
    function Install-Module { throw 'Unexpected installation' }
    function Read-Host { throw 'Unexpected prompt at startup' }
    . $testProfile
    Assert-ProfileTest (!$script:CTTOptions.Count) 'New installation must be opt-in'
    Assert-ProfileTest (![IO.File]::Exists($script:CTTSettingsFile)) 'Startup wrote settings'
    Assert-ProfileTest ($EDITOR -eq 'my-test-editor') 'Custom profile ignored'

    function Test-InteractiveShell { $true }
    function Read-Host($Prompt) { $script:answers.Dequeue() }
    function Set-Answers([string[]]$Values) { $script:answers = [Collections.Generic.Queue[string]]::new($Values) }

    Set-Answers @('0','n','n','n','n','n','n','n')
    Optimize-Profile
    Assert-ProfileTest (![IO.File]::Exists($script:CTTSettingsFile)) 'Cancellation saved settings'

    Set-Answers @('ctt-no-such-editor-2468','pwsh','invalid','y','n','n','n','y','n','y')
    Optimize-Profile
    $state = Optimize-Profile -Status
    Assert-ProfileTest ($state.Editor -eq 'pwsh' -and $state.LazyIcons -and $state.FastChecks) 'Options missing'
    Assert-ProfileTest (!$state.Predictor -and !$state.LazyChocolatey) 'Independent choices failed'
    Assert-ProfileTest (![IO.File]::Exists($script:CTTZoxideCache)) 'Unexpected cache'
    $EDITOR_Override = $null
    $script:CTTOptions = @{ Editor = $state.Editor; EditorPath = $state.EditorPath }
    Assert-ProfileTest ((Resolve-Editor) -eq $state.EditorPath -and [IO.Path]::IsPathRooted($state.EditorPath)) 'The editor must resolve to its path'
    . $testProfile
    Assert-ProfileTest ($EDITOR -eq 'my-test-editor') 'Saved settings superseded an override'
    Assert-ProfileTest ($script:CTTOptions.FastChecks) 'Preferences were not loaded'
    $stamp = Join-Path $folder 'stamp'
    Assert-ProfileTest (Test-ProfileUpdateDue $stamp 7) 'Missing date should retry'
    [IO.File]::WriteAllText($stamp, [datetime]::Today.ToString('yyyy-MM-dd'))
    Assert-ProfileTest (!(Test-ProfileUpdateDue $stamp 7)) 'Fresh date should skip'
    [IO.File]::WriteAllText($stamp, [datetime]::Today.AddDays(-7).ToString('yyyy-MM-dd'))
    Assert-ProfileTest (Test-ProfileUpdateDue $stamp 7) 'Seven days should trigger an update'
    [IO.File]::WriteAllText($stamp, [datetime]::Today.AddDays(10).ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture))
    Assert-ProfileTest (Test-ProfileUpdateDue $stamp -5) 'A negative interval should always trigger an update'

    function Test-InteractiveShell { $true }
    # A relative editor path must keep working from other folders.
    [IO.File]::WriteAllText((Join-Path $folder 'my-editor.ps1'), '')
    Push-Location $folder
    try {
        Set-Answers @('.\my-editor.ps1','n','n','n','n','n','n','y')
        Optimize-Profile
    } finally { Pop-Location }
    Assert-ProfileTest ((Optimize-Profile -Status).Editor -eq (Join-Path $folder 'my-editor.ps1')) 'Relative editor path was saved'

    # Rebuild a stale cache with a stand-in zoxide. Failures and removed settings must change nothing.
    $savedPath = $env:PATH
    try {
        $env:PATH = "$folder;$env:PATH"
        $tool = Join-Path $folder 'zoxide.cmd'
        [IO.File]::WriteAllText($tool, "@echo `$global:cttTestCache = 1`r`n")
        $settings = '{"Version":1,"Editor":"pwsh","CacheZoxide":true,"CacheZoxideTime":1}'
        [IO.File]::WriteAllText($script:CTTSettingsFile, $settings)
        $script:CTTStale = @('CacheZoxide')
        $global:LASTEXITCODE = 7
        Update-CTTCache
        $state = Optimize-Profile -Status
        Assert-ProfileTest ($state.CacheZoxideTime -eq [IO.File]::GetLastWriteTimeUtc($tool).Ticks -and $state.CacheZoxidePath -eq $tool) 'The stale cache was not rebuilt'
        Assert-ProfileTest ($state.Editor -eq 'pwsh') 'Rebuilding the cache changed a preference'
        Assert-ProfileTest ([IO.File]::ReadAllText($script:CTTZoxideCache) -match 'cttTestCache') 'The new cache was not saved'
        Assert-ProfileTest ($global:LASTEXITCODE -eq 7) 'Rebuilding the cache changed the exit code'

        [IO.File]::WriteAllText($tool, "@exit /b 1`r`n")
        [IO.File]::WriteAllText($script:CTTSettingsFile, $settings)
        Update-CTTCache
        Assert-ProfileTest ([IO.File]::ReadAllText($script:CTTSettingsFile) -ceq $settings) 'A failed rebuild changed the settings'
        [IO.File]::Delete($script:CTTSettingsFile)
        Update-CTTCache
        Assert-ProfileTest (![IO.File]::Exists($script:CTTSettingsFile)) 'Rebuilding the cache restored removed settings'

        # Changes made by another session while the tool runs must survive.
        $script:CTTOptions = @{}
        [IO.File]::WriteAllText($script:CTTSettingsFile, $settings)
        [IO.File]::WriteAllText($tool, "@del `"$script:CTTSettingsFile`"`r`n@echo `$null`r`n")
        Update-CTTCache
        Assert-ProfileTest (![IO.File]::Exists($script:CTTSettingsFile)) 'Rebuilding the cache undid a concurrent reset'
        [IO.File]::WriteAllText($script:CTTSettingsFile, $settings)
        $other = Join-Path $folder 'other.json'
        [IO.File]::WriteAllText($other, $settings.Replace('pwsh', 'code'))
        [IO.File]::WriteAllText($tool, "@copy /y `"$other`" `"$script:CTTSettingsFile`" >nul`r`n@echo `$null`r`n")
        Update-CTTCache
        $state = Optimize-Profile -Status
        Assert-ProfileTest ($state.Editor -eq 'code' -and $state.CacheZoxidePath -eq $tool) 'Rebuilding the cache lost a concurrent change'

        # Another installation that comes first on PATH replaces the cached one.
        [IO.File]::WriteAllText($tool, "@echo `$null`r`n")
        $script:CTTStale = @()
        $script:CTTOptions = @{ CacheZoxide = $true; CacheZoxidePath = 'C:\other\zoxide.exe' }
        [IO.File]::WriteAllText($script:CTTSettingsFile, '{"Version":1,"CacheZoxide":true,"CacheZoxidePath":"C:\\other\\zoxide.exe"}')
        Update-CTTCache
        Assert-ProfileTest ((Optimize-Profile -Status).CacheZoxidePath -eq $tool) 'The cache kept using another installation'
    } finally { $env:PATH = $savedPath }

    # A remote version without the wizard must not replace a configured profile, even in the session
    # that saved the first settings.
    $script:CTTOptions = @{}
    $PROFILE = [pscustomobject]@{ CurrentUserCurrentHost = (Join-Path $folder 'target.ps1') }
    $target = $PROFILE.CurrentUserCurrentHost
    [IO.File]::WriteAllText($target, $content)
    function Save-UriToFile($Uri, $OutFile) { [IO.File]::WriteAllText($OutFile, 'function Update-Profile {}') }
    Assert-ProfileTest (Update-Profile -WarningAction SilentlyContinue) 'An older remote version should count as checked'
    Assert-ProfileTest ([IO.File]::ReadAllText($target) -ceq $content) 'An older remote version replaced the profile'

    # The same applies when the first settings are saved while the background download is pending.
    $settings = [IO.File]::ReadAllText($script:CTTSettingsFile)
    [IO.File]::Delete($script:CTTSettingsFile)
    $timeFilePath = $stamp
    $web = [Net.HttpListener]::new()
    $port = Get-Random -Minimum 20000 -Maximum 40000
    $web.Prefixes.Add("http://127.0.0.1:$port/")
    $web.Start()
    try {
        $repo_root = "http://127.0.0.1:$port"
        Start-CTTProfileUpdate
        $pending = $web.GetContextAsync()
        Assert-ProfileTest ($pending.Wait(10000)) 'The worker did not contact the server'
        [IO.File]::WriteAllText($script:CTTSettingsFile, $settings)
        $bytes = [Text.Encoding]::UTF8.GetBytes('function Update-Profile {}')
        $pending.Result.Response.OutputStream.Write($bytes, 0, $bytes.Length)
        $pending.Result.Response.Close()
        $job = Get-Job -Name CTT-Update | Wait-Job -Timeout 10
        Assert-ProfileTest ($job.State -eq 'Completed') 'The background update did not finish'
        Remove-Job $job
    } finally { $web.Stop() }
    Assert-ProfileTest ([IO.File]::ReadAllText($target) -ceq $content) 'A background update ignored new settings'


    function Test-InteractiveShell { $true }
    Set-Answers @('n','y')
    Optimize-Profile -Reset
    Assert-ProfileTest ([IO.File]::Exists($script:CTTSettingsFile)) 'Declined reset removed settings'
    Optimize-Profile -Reset
    Assert-ProfileTest (![IO.File]::Exists($script:CTTSettingsFile)) 'Reset failed'
    Assert-ProfileTest ([IO.File]::ReadAllText($custom) -ceq $customText) 'Custom profile changed'
    [IO.File]::WriteAllText($script:CTTSettingsFile, '{')
    . $testProfile
    Assert-ProfileTest (!$script:CTTOptions.Count) 'Invalid JSON should use defaults'
    Write-Host 'PASS: Optimize-Profile'
} finally {
    [IO.Directory]::Delete($folder, $true)
}
