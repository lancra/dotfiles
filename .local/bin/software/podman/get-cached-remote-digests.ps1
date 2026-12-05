[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [psobject] $Image
)

$fullRepository = $Image.Repository
if (-not [string]::IsNullOrEmpty($Image.Namespace)) {
    $fullRepository = "$($Image.Namespace)/$fullRepository"
}

$cacheFilePath = & "$PSScriptRoot/get-remote-digest-cache-location.ps1" -Registry $Image.Registry -Repository $fullRepository

if (-not (Test-Path -Path $cacheFilePath)) {
    & "$PSScriptRoot/cache-digests-from-registry.ps1" -Registry $Image.Registry -Repository $fullRepository
}

Get-Content -Path $cacheFilePath |
    ConvertFrom-Json -AsHashtable
