<#
.SYNOPSIS
Opens the GitHub search page with the provided parameters.

.DESCRIPTION
Uses the provided parameters to construct query parameters that the GitHub
search page exposes. These parameters are set for the base URI and the default
browser is opened for the result.

.PARAMETER Text
The text to search for within GitHub.

.PARAMETER Type
The type of content to search, defaulting to code.

.PARAMETER Organization
The organizations to limit the search to.

.PARAMETER Repository
The repositories to limit the search to.

For any values that are prefixed with a colon, the colon is replaced by the
value of the GITHUB_REPOSITORY_PREFIX environment variable.

.PARAMETER Path
The paths to limit the search to.

.PARAMETER Language
The programming languages to limit the search to.

.PARAMETER RepositoryPrefix
The prefix to prepend to provided repositories. No prefix is applied by default.

.PARAMETER CaseSensitive
Denotes that the provided text should be searched by exact casing.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory, ValueFromPipeline)]
    [string] $Text,

    [Parameter()]
    [ValidateSet('code', 'commits', 'discussions', 'issues', 'pullrequests', 'packages', 'wikis')]
    [string] $Type = 'code',

    [Parameter()]
    [string[]] $Organization = @(),

    [Parameter()]
    [string[]] $Repository = @(),

    [Parameter()]
    [string[]] $Path = @(),

    [Parameter()]
    [string[]] $Language = @(),

    [Parameter()]
    [string] $RepositoryPrefix = '',

    [switch] $CaseSensitive
)

$typeMappings = @{
    packages = 'registrypackages'
}

function New-QueryTokenString {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Prefix,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $Token
    )
    begin {
        $encodedOpeningParenthesis = [uri]::EscapeDataString('(')
        $encodedClosingParenthesis = [uri]::EscapeDataString(')')
    }
    process {
        if (-not $Token) {
            return $null
        }

        $prefixedTokens = @($Token) |
            ForEach-Object {
                [uri]::EscapeDataString($Prefix + $_)
            }

        $tokenString = [string]::Join('+OR+', $prefixedTokens)
        if ($Token -is [array] -and $Token.Length -gt 1) {
            $tokenString = $encodedOpeningParenthesis + $tokenString + $encodedClosingParenthesis
        }

        return $tokenString
    }
}

function New-TextQueryTokenString {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    process {
        $textTokenString = $Text
        if ($CaseSensitive) {
            $textTokenString = [regex]::Escape($textTokenString)
            $textTokenString = $textTokenString.Replace('/', '\/')
            $textTokenString = "/(?-i)$textTokenString/"
        }

        $textTokenString = [uri]::EscapeDataString($textTokenString)
        return $textTokenString
    }
}

function Join-QueryTokenString {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string[]] $TokenString
    )
    process {
        $nonEmptyTokenStrings = @($TokenString) |
            Where-Object { $_ }

        [string]::Join('+', $nonEmptyTokenStrings)
    }
}

$qualifiedRepositories = $Repository |
    ForEach-Object {
        $repository = $_

        if ($repository.Substring(0, 1) -eq ':') {
            $repository = "$env:GITHUB_REPOSITORY_PREFIX$($repository.Substring(1))"
        }

        $RepositoryPrefix + $repository
    }

$query = Join-QueryTokenString -TokenString @(
    (New-QueryTokenString -Prefix 'org:' -Token $Organization),
    (New-QueryTokenString -Prefix 'repo:' -Token $qualifiedRepositories),
    (New-QueryTokenString -Prefix 'path:' -Token $Path),
    (New-QueryTokenString -Prefix 'language:' -Token $Language),
    (New-TextQueryTokenString)
)

$resolvedType = $typeMappings[$Type] ?? $Type

$uri = "https://github.com/search?type=$resolvedType&q=$query"
if ($PSCmdlet.ShouldProcess($uri, 'Start-Process')) {
    Start-Process -FilePath $uri
}
