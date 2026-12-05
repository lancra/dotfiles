[CmdletBinding()]
[OutputType([string])]
param(
    [Parameter(Mandatory)]
    [string] $Registry,

    [Parameter(Mandatory)]
    [string] $Repository
)

"$env:XDG_CACHE_HOME/image-digests/$Registry/$($Repository.Replace('/', '.')).json"
