using module ./software.psm1

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [InstallationId] $Id,

    [Parameter(Mandatory)]
    [string] $Script,

    [switch] $DryRun
)

$installationScope = & $PSScriptRoot/get-installation-scope.ps1 -Id $Id

$windowsPrincipal = New-Object System.Security.Principal.WindowsPrincipal(
    [System.Security.Principal.WindowsIdentity]::GetCurrent())
$executionScope = $windowsPrincipal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator) `
    ? ([InstallationScope]::Machine) `
    : ([InstallationScope]::User)

$command = [scriptblock]::Create("$Script -Id $($Id.Value)")
if ($installationScope -ne [InstallationScope]::Unset -and
    ($executionScope -band $installationScope) -eq [InstallationScope]::Unset) {
    $integrity = $installationScope -eq [InstallationScope]::Machine ? 'high' : 'medium'
    $command = [scriptblock]::Create("gsudo --integrity $integrity pwsh -NoProfile -File '$command'")
}

if ($DryRun) {
    Write-Output "& $command"
} else {
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    Invoke-Command -ScriptBlock $command
    $stopwatch.Stop()
    Write-Output "Completed in $($stopwatch.Elapsed.ToString('mm\:ss\.fff'))."
}
