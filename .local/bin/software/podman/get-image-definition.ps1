[CmdletBinding()]
[OutputType([psobject])]
param(
    [Parameter(Mandatory)]
    [string] $Registry,

    [Parameter(Mandatory)]
    [string] $Repository
)

$properties = @(
    @{ Name = 'ImmutableTagCheck'; Expression = { $_.immutableTagCheck } }
)
$imageDefinitionCollection = Get-Content -Path "$env:XDG_CONFIG_HOME/software/podman.json" |
    ConvertFrom-Json |
    Select-Object -ExpandProperty 'images'

$imageDefinition = $imageDefinitionCollection.PSObject.Properties |
    Where-Object -Property Name -EQ "$Registry/$Repository"
if (-not $imageDefinition) {
    return $null
}

$propertyNames = $properties |
    Select-Object -ExpandProperty Name
$imageDefinition.Value |
    Select-Object -Property $properties |
    Add-Member -MemberType NoteProperty -Name 'Registry' -Value $Registry -PassThru |
    Add-Member -MemberType NoteProperty -Name 'Repository' -Value $Repository -PassThru |
    Select-Object -Property (@('Registry', 'Repository') + $propertyNames)
