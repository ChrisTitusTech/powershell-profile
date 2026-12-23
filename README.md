# Pretty PowerShell

A clean PowerShell 7 profile for Windows Terminal with better colors, keybinds, Git shortcuts, file helpers, Terminal-Icons, oh-my-posh, and zoxide.

## Install

Run PowerShell as Administrator inside Windows Terminal:

```powershell
irm "https://github.com/ChrisTitusTech/powershell-profile/raw/main/setup.ps1" | iex
```

The installer:

- Backs up an existing profile with a timestamped `oldprofile-*.ps1` file.
- Installs this repository's `Microsoft.PowerShell_profile.ps1`.
- Installs Oh My Posh, zoxide, Terminal-Icons, and the CaskaydiaCove Nerd Font.
- Downloads the `cobalt2.omp.json` theme into your PowerShell profile directory.

The profile itself does not install packages, download themes, or upgrade PowerShell during shell startup. Missing optional tools are skipped with a warning.

After installing, restart Windows Terminal and set your PowerShell font to `CaskaydiaCove NF`.

## Profile updates

The profile checks for a new version every seven days in a background job that starts once the console is idle, so a slow or missing connection does not block the prompt. The check has a five-second limit, keeps the previous version as `Microsoft.PowerShell_profile.ps1.bak`, and the next session reports the update. A failed check is repeated in a later session. Closing the shell cancels it. Run `Get-Job -Name CTT-Update | Receive-Job` in the same session to inspect warnings.

Manual `Update-Profile` downloads stop after ten seconds. Windows PowerShell 5.1 has no background job support for this and uses the same limit at startup. A custom `Update-Profile_Override` still runs in the current session.

## Optional startup tuning

The standard installation keeps the existing startup tools. To tune them, open a fresh interactive PowerShell 7 console and run `Optimize-Profile`. The wizard runs only on request.

1. Pick an editor by number, enter an executable name or path, or keep automatic detection.
2. Load Terminal-Icons when the first directory listing needs it.
3. Load Chocolatey helpers on the first completion or `refreshenv` call.
4. Reuse a compatible Oh My Posh initialization script. The standard path and Git theme can render its first prompt while the profile loads. The rest of Oh My Posh then loads at the first idle prompt.
5. Cache the zoxide initializer.
6. Use faster checks for local files and PSReadLine.
7. Enable [CompletionPredictor](https://github.com/PowerShell/CompletionPredictor) for suggestions such as `cd vid` → `cd Videos` when that folder exists.

Each choice is independent. Press Enter to keep the displayed choice. Review the summary and confirm before saving. Restart PowerShell to apply changes. Run the command again to change a selection.

| Command | Effect |
| --- | --- |
| `Optimize-Profile` | Walk through setup again. |
| `Optimize-Profile -Status` | Show saved preferences. |
| `Optimize-Profile -Reset` | Confirm removal of the preferences and generated zoxide cache. |

Preferences live in `CTT.optimizations.json` beside the profile. The optional zoxide cache is `CTT.zoxide.ps1`. Existing overrides in `CTTcustom.ps1` take priority. Keep these files local. If a cached tool or theme changes, the next session uses normal initialization and rebuilds the cache once the console is idle.

CompletionPredictor requires PowerShell 7.2+ and PSReadLine 2.2.2+. When missing, the wizard asks separately before installing the module from PSGallery for the current user. The module loads at the first idle prompt. Resetting preferences leaves the installed module available for other profiles. Tab completion and history remain available without the plugin.

To run the offline regression checks from the repository root, use `pwsh -NoProfile -File ./tests/Optimize-Profile.Tests.ps1`.

## What's Included

- PSReadLine colors, list-view suggestions, and shell-friendly keybinds.
- Optional `Terminal-Icons`, `oh-my-posh`, and `zoxide` startup.
- Git shortcuts: `gs`, `ga`, `gcom`, `gp`, `gpull`, `gcl`, `lazyg`.
- File helpers: `touch`, `mkcd`, `trash`, `ff`, `head`, `sed`, `which`.
- Process/system helpers: `pgrep`, `pkill`, `k9`, `uptime`, `windev`, `winutil`, `winutildev`.
- Navigation/listing helpers: `g`, `docs`, `la`, `ll`.

Run `Show-Help` in PowerShell to see the full command list.

## Theme

By default, the profile uses:

```powershell
$Home\cobalt2.omp.json
```

Set `POSH_THEME` to use a different oh-my-posh theme path.

## Customize

Do not edit `Microsoft.PowerShell_profile.ps1` directly; it is updated from this repository.

Put personal customizations in your all-hosts profile:

```powershell
Edit-Profile
```

You can also place `CTTcustom.ps1` beside `Microsoft.PowerShell_profile.ps1`. It is loaded before this profile reads override variables and functions.

## Supported Overrides

Variables:

```powershell
$EDITOR_Override
$debug_Override
$repo_root_Override
$show_help_Override
$timeFilePath_Override
$updateInterval_Override
```

Functions:

```powershell
Debug-Message_Override
Update-Profile_Override
Update-PowerShell_Override
Clear-Cache_Override
Get-Theme_Override
WinUtilDev_Override
Set-PredictionSource_Override
```

Avoid calling the original function from its override, otherwise the override will recurse.

## Support

If this profile helps you, star the repo, share it, or sponsor development:
https://github.com/sponsors/ChrisTitusTech
