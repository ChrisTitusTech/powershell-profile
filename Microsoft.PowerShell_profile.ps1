### Chris Titus Tech's PowerShell profile

function Enable-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {
        Write-Verbose "Unable to enable TLS 1.2 explicitly: $_"
    }
}

Enable-Tls12

$script:ProfileRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Path $PROFILE.CurrentUserCurrentHost -Parent }
$script:CTTSettingsFile = [IO.Path]::Combine($script:ProfileRoot, 'CTT.optimizations.json')
$script:CTTZoxideCache = [IO.Path]::Combine($script:ProfileRoot, 'CTT.zoxide.ps1')
$script:CTTOptions = @{}
$script:CTTStale = @()
if ([IO.File]::Exists($script:CTTSettingsFile)) {
    try {
        $saved = [IO.File]::ReadAllText($script:CTTSettingsFile) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
        if ($saved -is [Collections.IDictionary] -and $saved.Version -eq 1) { $script:CTTOptions = $saved }
    } catch { Write-Warning 'Cannot read CTT.optimizations.json. Using defaults.' }
}

if ($script:CTTOptions.FastChecks) {
    $script:CustomProfile = [IO.Path]::Combine($script:ProfileRoot, 'CTTcustom.ps1')
    if ([IO.File]::Exists($script:CustomProfile)) { . $script:CustomProfile }
} else {
    $script:CustomProfile = Join-Path -Path $script:ProfileRoot -ChildPath 'CTTcustom.ps1'
    if (Test-Path -Path $script:CustomProfile -PathType Leaf) { . $script:CustomProfile }
}

function Test-InteractiveShell {
    try {
        return $Host.Name -eq 'ConsoleHost' -and
            -not [Console]::IsInputRedirected -and
            -not [Console]::IsOutputRedirected
    } catch {
        return $false
    }
}

function Get-ProfileDir {
    switch ($PSVersionTable.PSEdition) {
        'Core' { Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell'; break }
        'Desktop' { Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell'; break }
        default {
            throw "Unsupported PowerShell edition: $($PSVersionTable.PSEdition)"
        }
    }
}

function Test-Command {
    param([Parameter(Mandatory)][string]$Name)
    $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Save-UriToFile {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$OutFile
    )

    $client = New-Object System.Net.WebClient
    try {
        $download = $client.DownloadFileTaskAsync($Uri, $OutFile)
        if (-not $download.Wait(10000)) {
            $client.CancelAsync()
            throw 'The download timed out after 10 seconds.'
        }
    } finally {
        $client.Dispose()
    }
}

function Get-UriContent {
    param([Parameter(Mandatory)][string]$Uri)

    $client = New-Object System.Net.WebClient
    try {
        $client.DownloadString($Uri)
    } finally {
        $client.Dispose()
    }
}

$isInteractiveShell = Test-InteractiveShell
$debug = if ($null -ne $debug_Override) { [bool]$debug_Override } else { $false }
$repo_root = if ($repo_root_Override) { $repo_root_Override } else { 'https://raw.githubusercontent.com/ChrisTitusTech' }
$profileDir = if ($script:CTTOptions.FastChecks -and $PSVersionTable.PSEdition -eq 'Core') {
    [IO.Path]::Combine([Environment]::GetFolderPath('MyDocuments'), 'PowerShell')
} else { Get-ProfileDir }
$timeFilePath = if ($timeFilePath_Override) { $timeFilePath_Override }
    elseif ($script:CTTOptions.FastChecks) { [IO.Path]::Combine($profileDir, 'LastExecutionTime.txt') }
    else { Join-Path $profileDir 'LastExecutionTime.txt' }
$updateInterval = if ($null -ne $updateInterval_Override) { [int]$updateInterval_Override } else { 7 }
$showHelpOnLaunch = if ($null -ne $show_help_Override) { [bool]$show_help_Override } else { $false }

function Debug-Message {
    if (Get-Command -Name 'Debug-Message_Override' -ErrorAction SilentlyContinue) {
        Debug-Message_Override
        return
    }

    Write-Host '#######################################' -ForegroundColor Red
    Write-Host '#           Debug mode enabled        #' -ForegroundColor Red
    Write-Host '#          ONLY FOR DEVELOPMENT       #' -ForegroundColor Red
    Write-Host '#       Run Update-Profile to reset   #' -ForegroundColor Red
    Write-Host '#######################################' -ForegroundColor Red
}

if ($debug) {
    Debug-Message
}

# setup.ps1 installs a single script. Keep the wizard dormant until explicitly requested.
function Optimize-Profile {
    [CmdletBinding(DefaultParameterSetName = 'Setup')]
    param(
        [Parameter(ParameterSetName = 'Reset')][switch]$Reset,
        [Parameter(ParameterSetName = 'Status')][switch]$Status
    )

    $ErrorActionPreference = 'Stop'
    if ($PSVersionTable.PSEdition -ne 'Core') { throw 'Optimize-Profile requires PowerShell 7.' }
    function Confirm-Option($question, $enabled = $false) {
        $hint = if ($enabled) { '[Y/n]' } else { '[y/N]' }
        while ($true) {
            switch -Regex ((Read-Host "$question $hint").Trim()) {
                '^$' { return [bool]$enabled }
                '^(y|yes)$' { return $true }
                '^(n|no)$' { return $false }
            }
        }
    }

    $path = $script:CTTSettingsFile
    if ($Status) {
        if ([IO.File]::Exists($path)) { Get-Content -LiteralPath $path -Raw | ConvertFrom-Json }
        else { Write-Host 'Using profile defaults.' }
        return
    }
    if ($Reset) {
        if ([IO.File]::Exists($path) -and (Confirm-Option 'Restore profile defaults?')) {
            [IO.File]::Delete($path)
            [IO.File]::Delete($script:CTTZoxideCache)
            Write-Host 'Restart PowerShell.'
        }
        return
    }
    if (-not (Test-InteractiveShell)) { throw 'Run Optimize-Profile in an interactive PowerShell console.' }

    Write-Host 'Profile setup. Ctrl+C cancels before saving.'
    $choices = [ordered]@{ Version = 1 }
    $editors = @('code','codium','nvim','vim','notepad++','sublime_text','notepad')
    Write-Host '1/7  Editor   0 = Auto'
    for ($i = 0; $i -lt $editors.Count; $i++) { Write-Host "  $($i + 1)  $($editors[$i])" }
    $defaultEditor = if ($script:CTTOptions.Editor) { $script:CTTOptions.Editor } else { '0' }
    while ($true) {
        $name = (Read-Host "Number, command or path [$defaultEditor]").Trim().Trim('"')
        if (!$name) { $name = $defaultEditor }
        if ($name -eq '0') { break }
        if ($name -match '^[1-7]$') { $name = $editors[[int]$name - 1] }
        $app = Get-Command -Name ([WildcardPattern]::Escape($name)) -CommandType Application,ExternalScript -ErrorAction Ignore | Select-Object -First 1
        if ($app) {
            # A relative path would only work from the current folder.
            $choices.Editor = if ($name -match '[\\/]') { $app.Source } else { $name }
            $choices.EditorPath = $app.Source
            break
        }
        Write-Warning 'Editor not found.'
    }

    $questions = [ordered]@{
        LazyIcons = 'Load Terminal-Icons on the first listing?'
        LazyChocolatey = 'Load Chocolatey helpers on first use?'
        CachePrompt = 'Reuse the Oh My Posh initialization script?'
        CacheZoxide = 'Cache zoxide initialization?'
        FastChecks = 'Use fast file and PSReadLine checks?'
        Predictor = 'Suggest directories and commands with CompletionPredictor?'
    }
    $i = 1
    foreach ($key in $questions.Keys) {
        $i++
        $choices[$key] = Confirm-Option "$i/7  $($questions[$key])" $script:CTTOptions[$key]
    }
    [pscustomobject]$choices | Format-List | Out-Host
    if (!(Confirm-Option 'Save these choices?')) { return }

    if ($choices.Predictor) {
        $readLine = Get-Module PSReadLine
        if ($PSVersionTable.PSVersion -lt [version]'7.2' -or $readLine.Version -lt [version]'2.2.2') {
            Write-Warning 'CompletionPredictor requires PowerShell 7.2+ and PSReadLine 2.2.2+.'
            $choices.Predictor = $false
        } elseif (!(Get-Module -ListAvailable CompletionPredictor)) {
            $choices.Predictor = Confirm-Option 'Install CompletionPredictor from PSGallery for this user?'
            if ($choices.Predictor) {
                try { Install-Module CompletionPredictor -Scope CurrentUser -Repository PSGallery -ErrorAction Stop }
                catch { Write-Warning $_; $choices.Predictor = $false }
            }
        }
    }
    foreach ($option in 'LazyIcons','CachePrompt','CacheZoxide') {
        if (!$choices[$option]) { continue }
        try { Set-CTTCache $choices $option }
        catch {
            $choices[$option] = $false
            Write-Warning "$option - $_"
        }
    }
    Save-CTTText $path ($choices | ConvertTo-Json)
    Write-Host 'Saved. Restart PowerShell to apply.'
}

function Set-CTTCache($Choices, [string]$Option) {
    if ($Option -eq 'LazyIcons') {
        $icons = Get-Module -ListAvailable Terminal-Icons | Select-Object -First 1
        if ($icons) { $Choices.IconFormat = [IO.Path]::Combine($icons.ModuleBase, 'Terminal-Icons.format.ps1xml') }
        return
    }

    $tool = if ($Option -eq 'CacheZoxide') { 'zoxide' } else { 'oh-my-posh' }
    $exe = (Get-Command $tool -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    # Read the dates first. A file replaced while the cache is built must count as changed.
    $exeTime = [IO.File]::GetLastWriteTimeUtc($exe).Ticks
    if ($tool -eq 'zoxide') {
        $init = & $exe init --cmd z powershell | Out-String
        if ($LASTEXITCODE -or !$init.Trim()) { throw 'zoxide init failed.' }
        $null = [scriptblock]::Create($init)
        Save-CTTText $script:CTTZoxideCache $init
        $Choices.ZoxideEnvironment = "$env:_ZO_ECHO|$env:_ZO_RESOLVE_SYMLINKS|$env:_ZO_EXCLUDE_DIRS"
    } else {
        $theme = Resolve-OhMyPoshTheme
        if (!$theme) { throw 'Missing theme.' }
        $themeTime = [IO.File]::GetLastWriteTimeUtc($theme).Ticks
        $init = & $exe init pwsh --config $theme | Out-String
        # Only reuse a recognized file-based initialization. Never reuse a session ID.
        if ($LASTEXITCODE -or $init -notmatch "& '([^']+[\\/]init\.\d+\.ps1)'\s*$" -or ![IO.File]::Exists($Matches[1])) {
            throw 'Unrecognized Oh My Posh init format.'
        }
        $Choices.PromptScript = $Matches[1]
        $Choices.SecondaryPrompt = (& $exe print secondary --config $theme --shell=pwsh) -join "`n"
        $config = Get-Content -LiteralPath $theme -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $Choices.ParallelPrompt = ($config.blocks.Count -eq 1 -and $config.blocks[0].segments.Count -eq 2 -and
            $config.blocks[0].segments[0].type -eq 'path' -and $config.blocks[0].segments[1].type -eq 'git' -and
            !$config.async -and !$config.streaming -and !$config.transient_prompt -and !$config.shell_integration)
        $Choices.Theme = $theme
        $Choices.ThemeTime = $themeTime
    }
    $Choices[$Option + 'Path'] = $exe
    $Choices[$Option + 'Time'] = $exeTime
}

function Update-CTTCache {
    # Runs at the first idle prompt and rebuilds the cache of any tool or theme that changed.
    # A failure keeps the normal initialization and is retried in the next session.
    $exitCode = $global:LASTEXITCODE
    try {
        if (![IO.File]::Exists($script:CTTSettingsFile)) { return }
        $stale = @($script:CTTStale)
        foreach ($option in 'CachePrompt','CacheZoxide') {
            if (!$script:CTTOptions[$option] -or $option -in $stale) { continue }
            # Another installation may now come first on PATH. Searching for it would slow down startup.
            $tool = if ($option -eq 'CacheZoxide') { 'zoxide' } else { 'oh-my-posh' }
            $app = Get-Command $tool -CommandType Application -ErrorAction Ignore | Select-Object -First 1
            if ($app -and $app.Source -ne $script:CTTOptions[$option + 'Path']) { $stale += $option }
        }
        foreach ($option in $stale) {
            try {
                $cache = @{}
                Set-CTTCache $cache $option
                # Another session may have changed or removed the settings in the meantime.
                $saved = [IO.File]::ReadAllText($script:CTTSettingsFile) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
                if (!$saved[$option]) { continue }
                foreach ($key in $cache.Keys) { $saved[$key] = $cache[$key] }
                Save-CTTText $script:CTTSettingsFile ($saved | ConvertTo-Json)
            } catch { Write-Verbose "$option - $_" }
        }
    } catch { Write-Verbose $_ }
    finally { $global:LASTEXITCODE = $exitCode }
}

function Save-CTTText([string]$Path, [string]$Text) {
    $temp = "$Path.$([guid]::NewGuid()).tmp"
    try {
        [IO.File]::WriteAllText($temp, $Text)
        [IO.File]::Move($temp, $Path, $true)
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Test-CTTCache($option) {
    $exe = $script:CTTOptions[$option + 'Path']
    return $script:CTTOptions[$option] -and [IO.File]::Exists($exe) -and
        [IO.File]::GetLastWriteTimeUtc($exe).Ticks -eq $script:CTTOptions[$option + 'Time']
}


function Test-ProfileUpdateDue {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][int]$IntervalDays
    )

    if ($script:CTTOptions.FastChecks) {
        if ($IntervalDays -lt 0) { return $true }
        try {
            $last = [datetime]::ParseExact([IO.File]::ReadAllText($Path).Trim(), 'yyyy-MM-dd', [cultureinfo]::InvariantCulture)
            return ([datetime]::Today - $last).Days -ge $IntervalDays
        } catch { return $true }
    }

    if ($IntervalDays -lt 0 -or -not (Test-Path -Path $Path -PathType Leaf)) {
        return $true
    }

    $rawDate = (Get-Content -Path $Path -Raw -ErrorAction SilentlyContinue).Trim()
    if ([string]::IsNullOrWhiteSpace($rawDate)) {
        return $true
    }

    $lastRun = [datetime]::MinValue
    if (-not [datetime]::TryParseExact(
            $rawDate,
            'yyyy-MM-dd',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,
            [ref]$lastRun
        )) {
        return $true
    }

    return ((Get-Date).Date - $lastRun.Date).TotalDays -ge $IntervalDays
}

function Test-ProfileIsSymlink {
    $profileItem = Get-Item -LiteralPath $PROFILE.CurrentUserCurrentHost -Force -ErrorAction SilentlyContinue
    return $profileItem -and $profileItem.LinkType -eq 'SymbolicLink'
}

function Update-Profile {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param([switch]$Force)

    if (Get-Command -Name 'Update-Profile_Override' -ErrorAction SilentlyContinue) {
        Update-Profile_Override @PSBoundParameters
        return $true
    }

    $url = "$repo_root/powershell-profile/main/Microsoft.PowerShell_profile.ps1"
    $target = $PROFILE.CurrentUserCurrentHost
    $tempFile = Join-Path $env:TEMP "CTT-$([guid]::NewGuid()).ps1"

    try {
        Save-UriToFile -Uri $url -OutFile $tempFile

        if (!$Force -and [IO.File]::Exists($script:CTTSettingsFile) -and
            [IO.File]::ReadAllText($tempFile) -notmatch '(?m)^function Optimize-Profile\b') {
            Write-Warning 'The remote version lacks Optimize-Profile. Keeping the current profile.'
            return $true
        }

        $targetExists = Test-Path -Path $target -PathType Leaf
        $oldHash = if ($targetExists) { (Get-FileHash -Path $target).Hash } else { $null }
        $newHash = (Get-FileHash -Path $tempFile).Hash

        if (-not $Force -and $targetExists -and $oldHash -eq $newHash) {
            if ($isInteractiveShell) {
                Write-Host 'Profile is up to date.' -ForegroundColor Green
            }
            return $true
        }

        if ($PSCmdlet.ShouldProcess($target, 'Update PowerShell profile')) {
            $targetDir = Split-Path -Path $target -Parent
            if (-not (Test-Path -Path $targetDir)) {
                New-Item -Path $targetDir -ItemType Directory -Force | Out-Null
            }

            Copy-Item -Path $tempFile -Destination $target -Force
            Write-Host 'Profile has been updated. Restart your shell to use the new version.' -ForegroundColor Magenta
        }

        return $true
    } catch {
        Write-Warning "Unable to check for profile updates: $_"
        return $false
    } finally {
        Remove-Item -Path $tempFile -ErrorAction SilentlyContinue
    }
}

function Start-CTTProfileUpdate {
    $target = $PROFILE.CurrentUserCurrentHost
    $url = "$repo_root/powershell-profile/main/Microsoft.PowerShell_profile.ps1"
    # The worker must not use the caller's runspace or dot-source downloaded code.
    Start-ThreadJob -Name CTT-Update -ArgumentList $target,$url,$timeFilePath,$script:CTTSettingsFile -ScriptBlock {
        param($target, $url, $stamp, $settings)
        $ErrorActionPreference = 'Stop'
        $lock = $client = $temp = $null
        try {
            $lock = [IO.FileStream]::new("$target.update.lock", 'OpenOrCreate', 'ReadWrite', 'None', 1, [IO.FileOptions]::DeleteOnClose)
            $current = [IO.File]::ReadAllText($target)
            $client = [Net.Http.HttpClient]::new()
            $client.Timeout = [timespan]::FromSeconds(5)
            $client.MaxResponseContentBufferSize = 1MB
            # Poll so that closing the shell can stop the job instead of waiting for the timeout.
            $request = $client.GetStringAsync($url)
            while (!$request.IsCompleted) { Start-Sleep -Milliseconds 50 }
            $text = $request.GetAwaiter().GetResult()
            if ($current -cne $text) {
                $errors = $null
                $ast = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
                $functions = $ast.EndBlock.Statements.Where({ $_ -is [Management.Automation.Language.FunctionDefinitionAst] }).Name
                if ($errors.Count -or 'Update-Profile' -notin $functions) {
                    throw 'Incompatible profile. Keeping the current version.'
                }
                # Check now, because the first settings may have been saved during the download.
                if ([IO.File]::Exists($settings) -and 'Optimize-Profile' -notin $functions) {
                    Write-Warning 'Skipping older profile without Optimize-Profile.'
                } else {
                    $temp = "$target.$([guid]::NewGuid()).tmp"
                    [IO.File]::WriteAllText($temp, $text)
                    if ([IO.File]::ReadAllText($target) -cne $current -or (Get-Item -LiteralPath $target).LinkType) { return }
                    [IO.File]::Replace($temp, $target, "$target.bak")
                    [IO.File]::WriteAllText("$target.updated", '')
                }
            }
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($stamp))
            [IO.File]::WriteAllText($stamp, [datetime]::Today.ToString('yyyy-MM-dd',[cultureinfo]::InvariantCulture))
        } catch { Write-Warning $_ }
        finally {
            if ($client) { $client.Dispose() }
            if ($temp -and [IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
            if ($lock) { $lock.Dispose() }
        }
    } | Out-Null
}


function Invoke-ScheduledProfileUpdate {
    $notice = "$($PROFILE.CurrentUserCurrentHost).updated"
    if ($isInteractiveShell -and [IO.File]::Exists($notice)) {
        Remove-Item -LiteralPath $notice -ErrorAction SilentlyContinue
        Write-Host 'Profile has been updated. The previous version was saved with a .bak extension.' -ForegroundColor Magenta
    }

    if ($debug -or
        -not $isInteractiveShell -or
        -not (Test-ProfileUpdateDue -Path $timeFilePath -IntervalDays $updateInterval) -or
        (Test-ProfileIsSymlink)) {
        return
    }

    # Windows PowerShell 5.1 has no Start-ThreadJob and falls back to a bounded download.
    if (!${function:Update-Profile_Override} -and $PSVersionTable.PSEdition -eq 'Core') {
        # The worker does not share this session's location.
        $script:timeFilePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($timeFilePath)
        # Loading the job module takes a moment. Wait for the first idle prompt.
        Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -SupportEvent -Action { Start-CTTProfileUpdate }
        return
    }

    if (Update-Profile) {
        $timeDir = Split-Path -Path $timeFilePath -Parent
        if (-not (Test-Path -Path $timeDir)) {
            New-Item -Path $timeDir -ItemType Directory -Force | Out-Null
        }
        Get-Date -Format 'yyyy-MM-dd' | Set-Content -Path $timeFilePath
    }
}

function Update-PowerShell {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    if (Get-Command -Name 'Update-PowerShell_Override' -ErrorAction SilentlyContinue) {
        Update-PowerShell_Override @PSBoundParameters
        return
    }

    if (-not (Test-Command winget)) {
        Write-Warning 'winget is required to update PowerShell automatically.'
        return
    }

    try {
        $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/PowerShell/PowerShell/releases/latest' -ErrorAction Stop
        $currentVersion = [version]$PSVersionTable.PSVersion
        $latestVersion = [version]($release.tag_name -replace '^v', '')

        if ($currentVersion -ge $latestVersion) {
            Write-Host "PowerShell $currentVersion is up to date." -ForegroundColor Green
            return
        }

        if ($PSCmdlet.ShouldProcess("PowerShell $currentVersion", "Upgrade to $latestVersion")) {
            winget upgrade --id Microsoft.PowerShell --exact --accept-source-agreements --accept-package-agreements
            if ($LASTEXITCODE -ne 0) {
                Write-Error "winget failed to update PowerShell. Exit code: $LASTEXITCODE"
                return
            }
            Write-Host 'PowerShell has been updated. Restart your shell to use the new version.' -ForegroundColor Magenta
        }
    } catch {
        Write-Error "Failed to update PowerShell. Error: $_"
    }
}

function Clear-Cache {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    if (Get-Command -Name 'Clear-Cache_Override' -ErrorAction SilentlyContinue) {
        Clear-Cache_Override @PSBoundParameters
        return
    }

    $paths = @(
        "$env:SystemRoot\Prefetch\*",
        "$env:SystemRoot\Temp\*",
        "$env:TEMP\*",
        "$env:LOCALAPPDATA\Microsoft\Windows\INetCache\*"
    )

    foreach ($path in $paths) {
        if ($PSCmdlet.ShouldProcess($path, 'Remove cached files')) {
            Remove-Item -Path $path -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Initialize-CTTIcon {
    if (!$script:CTTIconsPending) { return }
    $script:CTTIconsPending = $false
    # The format file calls Terminal-Icons\Format-TerminalIcons on first display.
    Update-FormatData -PrependPath $script:CTTOptions.IconFormat
}

function Initialize-OptionalModule {
    if (-not $isInteractiveShell) {
        return
    }

    if ($script:CTTOptions.LazyIcons -and [IO.File]::Exists($script:CTTOptions.IconFormat) -and $PSModuleAutoLoadingPreference -ne 'None') {
        # Registering the format file is slow enough to notice, so wait for the first idle prompt.
        $script:CTTIconsPending = $true
        Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -SupportEvent -Action { Initialize-CTTIcon }
    } elseif (Get-Module -ListAvailable -Name Terminal-Icons) {
        if ($script:CTTOptions.LazyIcons) { $script:CTTStale += 'LazyIcons' }
        Import-Module -Name Terminal-Icons -ErrorAction SilentlyContinue
    } elseif ($isInteractiveShell) {
        Write-Warning 'Terminal-Icons module is not installed. Run setup.ps1 to install dependencies.'
    }

    $chocolateyProfile = if ($env:ChocolateyInstall) {
        [IO.Path]::Combine($env:ChocolateyInstall, 'helpers\chocolateyProfile.psm1')
    } else {
        $null
    }

    if ($chocolateyProfile -and [IO.File]::Exists($chocolateyProfile)) {
        if (!$script:CTTOptions.LazyChocolatey) {
            Import-Module $chocolateyProfile -ErrorAction SilentlyContinue
            return
        }
        function global:Update-SessionEnvironment {
            Import-Module "$env:ChocolateyInstall\helpers\chocolateyProfile.psm1" -Global -ErrorAction Stop
            chocolateyProfile\Update-SessionEnvironment @args
        }
        Set-Alias -Name refreshenv -Value Update-SessionEnvironment -Scope Global
        Register-ArgumentCompleter -Native -CommandName choco,choco.exe -ScriptBlock {
            param($word, $ast, $cursor)
            Import-Module "$env:ChocolateyInstall\helpers\chocolateyProfile.psm1" -Global -ErrorAction Stop
            & (Get-Module chocolateyProfile) {
                param($line, $pos)
                ChocolateyTabExpansion ($line.Substring(0, [Math]::Min($line.Length, $pos)).PadRight($pos))
            } ([string]$ast) $cursor
        }
    }
}

function Resolve-Editor {
    if ($EDITOR_Override) {
        return $EDITOR_Override
    }

    if ($script:CTTOptions.Editor -and [IO.File]::Exists($script:CTTOptions.EditorPath)) {
        # A bare name would fail for vim, because the vim alias would point to itself.
        return $script:CTTOptions.EditorPath
    }

    foreach ($candidate in 'nvim', 'pvim', 'vim', 'vi', 'code', 'codium', 'notepad++', 'sublime_text') {
        if (Test-Command $candidate) {
            return $candidate
        }
    }

    return 'notepad'
}

Initialize-OptionalModule

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$EDITOR = Resolve-Editor
Set-Alias -Name vim -Value $EDITOR -Force

if ($isInteractiveShell) {
    try {
        $adminSuffix = if ($isAdmin) { ' [ADMIN]' } else { '' }
        $Host.UI.RawUI.WindowTitle = "PowerShell $($PSVersionTable.PSVersion)$adminSuffix"
    } catch {
        Write-Verbose "Unable to set console title: $_"
    }
}

function prompt {
    $marker = if ($isAdmin) { '#' } else { '$' }
    "[$(Get-Location)] $marker "
}

function Edit-Profile {
    & $EDITOR $PROFILE.CurrentUserAllHosts
}
Set-Alias -Name ep -Value Edit-Profile -Force

function Invoke-Profile {
    . $PROFILE.CurrentUserCurrentHost
}

function touch {
    param([Parameter(Mandatory)][string]$File)

    if (Test-Path -Path $File) {
        (Get-Item -Path $File).LastWriteTime = Get-Date
    } else {
        New-Item -Path $File -ItemType File -Force | Out-Null
    }
}

function mkcd {
    param([Parameter(Mandatory)][string]$Path)
    New-Item -Path $Path -ItemType Directory -Force | Out-Null
    Set-Location -Path $Path
}

function ff {
    param([Parameter(Mandatory)][string]$Name)
    Get-ChildItem -Recurse -Filter "*$Name*" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName
}

function pubip {
    (Get-UriContent -Uri 'https://ifconfig.me/ip').Trim()
}

function winutil {
    & ([ScriptBlock]::Create((Invoke-RestMethod -Uri 'https://christitus.com/win'))) @args
}

function winutildev {
    if (Get-Command -Name 'WinUtilDev_Override' -ErrorAction SilentlyContinue) {
        WinUtilDev_Override @args
        return
    }

    & ([ScriptBlock]::Create((Invoke-RestMethod -Uri 'https://christitus.com/windev'))) @args
}

function windev {
    $winutilRepo = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'github\winutil'
    $compileScript = Join-Path $winutilRepo 'Compile.ps1'
    $compiledScript = Join-Path $winutilRepo 'winutil.ps1'

    if (-not (Test-Path -LiteralPath $compileScript -PathType Leaf)) {
        throw "WinUtil's Compile.ps1 was not found at '$compileScript'."
    }

    Push-Location -LiteralPath $winutilRepo
    try {
        & $compileScript
        if (-not $?) {
            throw 'WinUtil compilation failed.'
        }
    } finally {
        Pop-Location
    }

    if (-not (Test-Path -LiteralPath $compiledScript -PathType Leaf)) {
        throw "WinUtil compilation did not create '$compiledScript'."
    }

    $shell = if (Test-Command pwsh) { 'pwsh.exe' } else { 'powershell.exe' }
    Start-Process -FilePath $shell -WorkingDirectory $winutilRepo -ArgumentList @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', $compiledScript
    )
}

function admin {
    $cwd = (Get-Location).ProviderPath
    $shell = if (Test-Command pwsh) { 'pwsh.exe' } else { 'powershell.exe' }
    $shellArgs = if ($args.Count -gt 0) { @('-NoExit', '-Command', ($args -join ' ')) } else { @('-NoExit') }

    if (Test-Command wt) {
        Start-Process wt -Verb RunAs -ArgumentList (@('-d', $cwd, $shell) + $shellArgs)
    } else {
        Start-Process $shell -Verb RunAs -WorkingDirectory $cwd -ArgumentList $shellArgs
    }
}
Set-Alias -Name su -Value admin -Force

function uptime {
    $boot = if (Get-Command Get-Uptime -ErrorAction SilentlyContinue) {
        Get-Uptime -Since
    } else {
        (Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime
    }

    (Get-Date) - $boot | Select-Object Days, Hours, Minutes, Seconds
}

function unzip {
    param([Parameter(Mandatory)][string]$File)

    if (-not (Test-Path -Path $File -PathType Leaf)) {
        Write-Error "File not found: $File"
        return
    }

    Expand-Archive -Path $File -DestinationPath (Get-Location) -Force
}

function grep {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Pattern,
        [Parameter(Position = 1)][string]$Path,
        [Parameter(ValueFromPipeline)][object]$InputObject
    )

    begin {
        $pipelineInput = [System.Collections.Generic.List[object]]::new()
    }

    process {
        if ($PSBoundParameters.ContainsKey('InputObject')) {
            $pipelineInput.Add($InputObject)
        }
    }

    end {
        if ($Path) {
            Get-ChildItem -Path $Path -Recurse -File -ErrorAction SilentlyContinue | Select-String -Pattern $Pattern
        } elseif ($pipelineInput.Count -gt 0) {
            $pipelineInput | Select-String -Pattern $Pattern
        } else {
            Write-Error 'Usage: grep <pattern> [path] or pipe input to grep'
        }
    }
}

function df { Get-Volume }

function sed {
    param(
        [Parameter(Mandatory)][string]$File,
        [Parameter(Mandatory)][string]$Find,
        [Parameter(Mandatory)][string]$Replace
    )

    (Get-Content -Path $File).Replace($Find, $Replace) | Set-Content -Path $File
}

function which {
    param([Parameter(Mandatory)][string]$Name)
    Get-Command -Name $Name | Select-Object -ExpandProperty Definition
}

function export {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Value
    )
    Set-Item -Path "env:$Name" -Value $Value -Force
}

function pkill {
    param([Parameter(Mandatory)][string]$Name)
    Get-Process -Name $Name -ErrorAction SilentlyContinue | Stop-Process -Force
}

function pgrep {
    param([Parameter(Mandatory)][string]$Name)
    Get-Process -Name $Name -ErrorAction SilentlyContinue
}

function head {
    param([Parameter(Mandatory)][string]$Path, [int]$n = 10)
    Get-Content -Path $Path -Head $n
}

function tail {
    param([Parameter(Mandatory)][string]$Path, [int]$n = 10, [switch]$f)
    Get-Content -Path $Path -Tail $n -Wait:$f
}

function nf {
    param([Parameter(Mandatory)][string]$Name)
    New-Item -ItemType File -Path . -Name $Name -Force | Out-Null
}

function trash {
    param([Parameter(Mandatory)][string]$Path)

    $resolvedPath = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $resolvedPath) {
        Write-Error "Item not found: $Path"
        return
    }

    $fullPath = $resolvedPath.ProviderPath
    $item = Get-Item -LiteralPath $fullPath
    $parentPath = if ($item.PSIsContainer) {
        if ($item.Parent) { $item.Parent.FullName } else { Split-Path -Path $item.FullName -Parent }
    } else {
        $item.DirectoryName
    }

    if ([string]::IsNullOrWhiteSpace($parentPath)) {
        Write-Error "Cannot move root path to Recycle Bin: $fullPath"
        return
    }

    $shell = New-Object -ComObject 'Shell.Application'
    $shellFolder = $shell.NameSpace($parentPath)
    $shellItem = if ($shellFolder) { $shellFolder.ParseName($item.Name) } else { $null }

    if ($shellItem) {
        $shellItem.InvokeVerb('delete')
    } else {
        Write-Error "Could not move item to Recycle Bin: $fullPath"
    }
}

function docs {
    Set-Location -Path ([Environment]::GetFolderPath('MyDocuments'))
}

function dtop {
    Set-Location -Path ([Environment]::GetFolderPath('Desktop'))
}

function k9 { param([Parameter(Mandatory)][string]$Name) pkill $Name }
function la { Get-ChildItem | Format-Table -AutoSize }
function ll { Get-ChildItem -Force | Format-Table -AutoSize }
function gs { git status }
function ga { git add . }
function gc { git commit -m ($args -join ' ') }
function gpush { git push @args }
function gpull { git pull @args }
function gcl { git clone @args }

function g {
    if (Get-Command __zoxide_z -ErrorAction SilentlyContinue) {
        __zoxide_z github
    } elseif (Test-Path -Path "$HOME\github") {
        Set-Location "$HOME\github"
    }
}

function gcom {
    git add .
    git commit -m ($args -join ' ')
}

function lazyg {
    git add .
    git commit -m ($args -join ' ')
    git push
}

function sysinfo { Get-ComputerInfo }

function flushdns {
    Clear-DnsClientCache
    Write-Host 'DNS has been flushed'
}

function cpy { Set-Clipboard ($args -join ' ') }
function pst { Get-Clipboard }

function Set-PSReadLineOptionsCompat {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][hashtable]$Options)

    $safeOptions = $Options.Clone()
    if ($PSVersionTable.PSEdition -ne 'Core') {
        $safeOptions.Remove('PredictionSource')
        $safeOptions.Remove('PredictionViewStyle')
    }

    if ($PSCmdlet.ShouldProcess('PSReadLine', 'Set PSReadLine options')) {
        Set-PSReadLineOption @safeOptions
    }
}

function Set-PredictionSource {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    if (${function:Set-PredictionSource_Override} -or (!$script:CTTOptions.FastChecks -and (Get-Command -Name 'Set-PredictionSource_Override' -ErrorAction SilentlyContinue))) {
        Set-PredictionSource_Override
        return
    }

    if ($PSCmdlet.ShouldProcess('PSReadLine', 'Set prediction source')) {
        if ($PSVersionTable.PSEdition -eq 'Core') {
            Set-PSReadLineOption -PredictionSource HistoryAndPlugin
        }

        Set-PSReadLineOption -MaximumHistoryCount 10000
    }
}

function Initialize-PSReadLine {
    if (!$isInteractiveShell) { return }
    $bundled = $script:CTTOptions.FastChecks -and [IO.File]::Exists("$PSHOME\Modules\PSReadLine\PSReadLine.psd1")
    if (!$bundled -and !(Get-Module -ListAvailable -Name PSReadLine)) {
        return
    }

    $options = @{
        EditMode                    = 'Windows'
        HistoryNoDuplicates        = $true
        HistorySearchCursorMovesToEnd = $true
        PredictionSource           = 'History'
        PredictionViewStyle        = 'ListView'
        BellStyle                  = 'None'
        Colors                     = @{
            Command   = '#87CEEB'
            Parameter = '#98FB98'
            Operator  = '#FFB6C1'
            Variable  = '#DDA0DD'
            String    = '#FFDAB9'
            Number    = '#B0E0E6'
            Type      = '#F0E68C'
            Comment   = '#D3D3D3'
            Keyword   = '#8367c7'
            Error     = '#FF6347'
        }
    }

    Set-PSReadLineOptionsCompat -Options $options
    Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
    Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
    Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
    Set-PSReadLineKeyHandler -Chord 'Ctrl+d' -Function DeleteChar
    Set-PSReadLineKeyHandler -Chord 'Ctrl+w' -Function BackwardDeleteWord
    Set-PSReadLineKeyHandler -Chord 'Alt+d' -Function DeleteWord
    Set-PSReadLineKeyHandler -Chord 'Ctrl+LeftArrow' -Function BackwardWord
    Set-PSReadLineKeyHandler -Chord 'Ctrl+RightArrow' -Function ForwardWord
    Set-PSReadLineKeyHandler -Chord 'Ctrl+z' -Function Undo
    Set-PSReadLineKeyHandler -Chord 'Ctrl+y' -Function Redo

    Set-PSReadLineOption -AddToHistoryHandler {
        param([string]$line)
        $line -notmatch '(?i)(password|secret|token|apikey|connectionstring)'
    }

    if ($script:CTTIconsPending -and !$script:CTTReadLine -and $function:PSConsoleHostReadLine) {
        # The first command can run before the console is ever idle. Register the icons once it is read.
        $script:CTTReadLine = $function:PSConsoleHostReadLine
        function global:PSConsoleHostReadLine {
            & $script:CTTReadLine
            Initialize-CTTIcon
        }
    }

    Set-PredictionSource
    if ($script:CTTOptions.Predictor -and $PSVersionTable.PSVersion -ge [version]'7.2' -and
        (Get-Module PSReadLine).Version -ge [version]'2.2.2') {
        # Loading the predictor creates a second runspace. Wait for the first idle prompt.
        Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -SupportEvent -Action {
            try { Import-Module CompletionPredictor -Global -ErrorAction Stop }
            catch { Write-Warning 'CompletionPredictor unavailable. Run Optimize-Profile to configure it again.' }
        }
    }
}

function Register-CustomCompletion {
    if (-not $isInteractiveShell) {
        return
    }

    $completionMap = @{
        git  = @('status', 'add', 'commit', 'push', 'pull', 'clone', 'checkout')
        npm  = @('install', 'start', 'run', 'test', 'build')
        deno = @('run', 'compile', 'bundle', 'test', 'lint', 'fmt', 'cache', 'info', 'doc', 'upgrade')
    }

    Register-ArgumentCompleter -Native -CommandName git, npm, deno -ScriptBlock {
        param($wordToComplete, $commandAst, $cursorPosition)
        $null = $cursorPosition
        $completionWord = $wordToComplete
        $map = $completionMap
        $command = $commandAst.CommandElements[0].Value
        if ($map.ContainsKey($command)) {
            $map[$command] |
                Where-Object { $_ -like "$completionWord*" } |
                ForEach-Object { [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_) }
        }
    }.GetNewClosure()

    if (Test-Command dotnet) {
        Register-ArgumentCompleter -Native -CommandName dotnet -ScriptBlock {
            param($wordToComplete, $commandAst, $cursorPosition)
            $null = $wordToComplete
            dotnet complete --position $cursorPosition $commandAst.ToString() |
                ForEach-Object { [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_) }
        }
    }
}

function Resolve-OhMyPoshTheme {
    $candidates = @(
        $env:POSH_THEME,
        (Join-Path $profileDir 'cobalt2.omp.json'),
        (Join-Path $HOME 'cobalt2.omp.json')
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }

    foreach ($candidate in $candidates) {
        if (Test-Path -Path $candidate -PathType Leaf) {
            return $candidate
        }
    }

    return $null
}

function Start-CTTFirstPrompt {
    # Only overlap rendering for the bundled single-line path/git theme.
    $settings = $script:CTTOptions
    if (!$isInteractiveShell -or !$settings.ParallelPrompt -or ${function:Get-Theme_Override} -or
        $env:POSH_THEME -or $PWD.Provider.Name -ne 'FileSystem' -or
        !(Test-CTTCache 'CachePrompt') -or ![IO.File]::Exists($settings.PromptScript) -or
        $settings.Theme -ne "$profileDir\cobalt2.omp.json" -or
        [IO.File]::GetLastWriteTimeUtc($settings.Theme).Ticks -ne $settings.ThemeTime) { return }
    try {
        $info = [Diagnostics.ProcessStartInfo]::new()
        $info.FileName = $settings.CachePromptPath
        $info.WorkingDirectory = $PWD.ProviderPath
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardOutput = $info.RedirectStandardError = $true
        $info.StandardOutputEncoding = [Text.Encoding]::UTF8
        $env:POSH_SESSION_ID = [guid]::NewGuid().ToString()
        $env:POSH_CONFIG = $settings.Theme
        $info.Arguments = "print primary --save-cache --shell=pwsh --shell-version=$($PSVersionTable.PSVersion) --status=0 --no-status=true --terminal-width=$([Console]::WindowWidth)"
        $proc = [Diagnostics.Process]::new()
        $proc.StartInfo = $info
        # Launching the packaged executable is slow. The native delegate runs without this runspace.
        $script:CTTRender = @{
            Started = [Threading.Tasks.Task]::Run([Func[bool]]$proc.Start)
            Process = $proc
            Location = $PWD.ProviderPath
            Session = $env:POSH_SESSION_ID
        }
    } catch { Write-Verbose $_ }
}

function Initialize-CTTPrompt {
    if ($script:CTTPoshPrompt) { return }
    # Other tools may have wrapped the current prompt. Keep it and load Oh My Posh behind it.
    $current = $function:prompt
    & $script:CTTOptions.PromptScript
    $script:CTTPoshPrompt = if ($function:prompt -ne $current) { $function:prompt } else { { "PS $PWD> " } }
    Set-Item -Path Function:global:prompt -Value $current
}

function Initialize-PromptTool {
    if (-not $isInteractiveShell) {
        return
    }

    if (${function:Get-Theme_Override} -or (!$script:CTTOptions.FastChecks -and (Get-Command -Name 'Get-Theme_Override' -ErrorAction SilentlyContinue))) {
        Get-Theme_Override
    } elseif ($script:CTTOptions.CachePrompt -and (Test-CTTCache 'CachePrompt') -and
        [IO.File]::Exists($script:CTTOptions.PromptScript) -and
        $script:CTTOptions.Theme -eq $(if ($env:POSH_THEME) { $env:POSH_THEME } else { "$profileDir\cobalt2.omp.json" }) -and
        [IO.File]::GetLastWriteTimeUtc($script:CTTOptions.Theme).Ticks -eq $script:CTTOptions.ThemeTime) {
        $env:POSH_SESSION_ID = if ($script:CTTRender) { $script:CTTRender.Session } else { [guid]::NewGuid().ToString() }
        $env:POSH_CONFIG = $script:CTTOptions.Theme
        if ($script:CTTOptions.SecondaryPrompt) { $global:_ompSecondaryPrompt = $script:CTTOptions.SecondaryPrompt }
        if (!$script:CTTRender) {
            & $script:CTTOptions.PromptScript
        } else {
            # The first prompt is already rendering. Load Oh My Posh when idle or before the second prompt.
            $script:CTTPoshPrompt = $null
            Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -SupportEvent -Action { Initialize-CTTPrompt }
            function global:prompt {
                if ($script:CTTRender) {
                    $first = $script:CTTRender
                    $script:CTTRender = $null
                    try {
                        # Waiting is never slower than rendering the same prompt again.
                        $reader = if ($first.Location -eq $PWD.ProviderPath -and $first.Started.Wait(5000)) {
                            $first.Process.StandardOutput.ReadToEndAsync()
                        }
                        if ($reader -and $reader.Wait(5000) -and $first.Process.WaitForExit(1000) -and
                            $first.Process.ExitCode -eq 0 -and $reader.Result) {
                            $output = $reader.Result
                            # Remove Oh My Posh's line count marker before PSReadLine redraws.
                            if ($output -match '^\u001b\]7777;(\d+)\u0007') {
                                Set-PSReadLineOption -ExtraPromptLineCount ([int]$Matches[1])
                                $output = $output.Substring($Matches[0].Length)
                            }
                            return $output
                        }
                    } catch { Write-Verbose $_ }
                    finally {
                        # Disposing does not stop a renderer that took too long.
                        try { if ($first.Started.Wait(1000) -and !$first.Process.HasExited) { $first.Process.Kill($true) } }
                        catch { Write-Verbose $_ }
                        $first.Process.Dispose()
                    }
                }
                Initialize-CTTPrompt
                & $script:CTTPoshPrompt
            }
        }
    } elseif (Test-Command oh-my-posh) {
        if ($script:CTTOptions.CachePrompt) { $script:CTTStale += 'CachePrompt' }
        $theme = Resolve-OhMyPoshTheme
        if ($theme) {
            oh-my-posh init pwsh --config $theme | Invoke-Expression
        } elseif ($isInteractiveShell) {
            Write-Warning 'Oh My Posh theme not found. Run setup.ps1 to install cobalt2.omp.json.'
        }
    } elseif ($isInteractiveShell) {
        Write-Warning 'oh-my-posh is not installed. Run setup.ps1 to install dependencies.'
    }

    if ($script:CTTOptions.CacheZoxide -and (Test-CTTCache 'CacheZoxide') -and
        [IO.File]::Exists($script:CTTZoxideCache) -and
        $script:CTTOptions.ZoxideEnvironment -eq "$env:_ZO_ECHO|$env:_ZO_RESOLVE_SYMLINKS|$env:_ZO_EXCLUDE_DIRS") {
        . $script:CTTZoxideCache
    } elseif (Test-Command zoxide) {
        if ($script:CTTOptions.CacheZoxide) { $script:CTTStale += 'CacheZoxide' }
        Invoke-Expression (& { (zoxide init --cmd z powershell | Out-String) })
    } elseif ($isInteractiveShell) {
        Write-Warning 'zoxide is not installed. Run setup.ps1 to install dependencies.'
    }

    if ($script:CTTStale -or $script:CTTOptions.CachePrompt -or $script:CTTOptions.CacheZoxide) {
        Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -SupportEvent -Action { Update-CTTCache }
    }
}

function Show-Help {
    @'
PowerShell Profile Help
=======================

Profile:
  Edit-Profile      Open the current user's all-hosts profile for editing.
  Invoke-Profile    Reload this profile in the current session.
  Optimize-Profile  Choose startup options interactively. Use -Status or -Reset.
  Update-Profile    Check for profile updates.
  Update-PowerShell Check for the latest PowerShell release and update with winget.

Git:
  g                 Go to the GitHub directory with zoxide fallback.
  ga                git add .
  gc <message>      git commit -m <message>
  gcl <repo>        git clone <repo>
  gcom <message>    git add .; git commit -m <message>
  gp/gpush          git push
  gpull             git pull
  gs                git status
  lazyg <message>   git add .; git commit -m <message>; git push

Shortcuts:
  cpy <text>        Copy text to the clipboard.
  df                Show volume information.
  docs/dtop         Go to Documents/Desktop.
  ff <name>         Find files recursively by name.
  flushdns          Clear the DNS cache.
  grep <regex> [p]  Search files or piped input.
  head/tail         Show the first or last lines of a file.
  k9/pkill <name>   Kill processes by name.
  la/ll             List visible/all files.
  mkcd <dir>        Create and enter a directory.
  nf/touch <file>   Create a file.
  pgrep <name>      Find processes by name.
  pst               Paste clipboard text.
  sed <f> <a> <b>   Replace text in a file.
  sysinfo           Show system information.
  unzip <file>      Extract a zip file here.
  uptime            Show system uptime.
  which <name>      Show command path.
  windev            Compile and run the local WinUtil checkout.
  winutil           Run the latest WinUtil release script.
  winutildev        Run the latest WinUtil prerelease script.
'@ | Write-Host
}

Set-Alias -Name gp -Value gpush -Force

if ($script:CTTOptions.CachePrompt) { Start-CTTFirstPrompt }
Initialize-PSReadLine
Register-CustomCompletion
Initialize-PromptTool
Invoke-ScheduledProfileUpdate

if ($showHelpOnLaunch) {
    Show-Help
} elseif ($isInteractiveShell) {
    Write-Host "Use 'Show-Help' to display help" -ForegroundColor Yellow
}
