[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $Registry,

    [Parameter(Mandatory)]
    [string] $Repository
)

function New-CurlCommand {
    [CmdletBinding()]
    [OutputType([scriptblock])]
    param(
        [Parameter(Mandatory)]
        [string] $Url,

        [Parameter()]
        [string] $Token,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]] $Option
    )
    process {
        $arguments = @(
            'curl',
            '--silent'
        )

        if (-not [string]::IsNullOrEmpty($Token)) {
            $arguments += "--header 'Authorization: Bearer $Token'"
        }

        $arguments += $Option
        $arguments += "'$Url'"

        return [scriptblock]::Create("$arguments")
    }
}

function Get-Tags {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter()]
        [string] $Token
    )
    process {
        $urlFormat = "https://$Registry{0}"
        $responsePath = "$([System.IO.Path]::GetTempFileName()).json"
        $urlGroupName = 'url'
        $linkPattern = "<(?<$urlGroupName>.*?)>; rel=`"next`""

        $hasNextRequest = $true
        $url = $urlFormat -f "/v2/$Repository/tags/list?n=1000"

        $tags = @()
        while ($hasNextRequest) {
            $getTagsCommandArguments = @{
                Url = $url
                Token = $Token
                Option = @(
                    "--output '$responsePath'",
                    "--write-out '%header{Link}'"
                )
            }
            $getTagsCommand = New-CurlCommand @getTagsCommandArguments

            $link = Invoke-Command -ScriptBlock $getTagsCommand
            $tags += (Get-Content -Path $responsePath |
                ConvertFrom-Json |
                Select-Object -ExpandProperty 'tags')

            $hasNextRequest = $null -ne $link
            $linkUrl = $link |
                Select-String -Pattern $linkPattern |
                Select-Object -ExpandProperty Matches |
                Select-Object -ExpandProperty Groups |
                Where-Object -Property Name -EQ $urlGroupName |
                Select-Object -ExpandProperty Value
            $url = $urlFormat -f $linkUrl
        }

        Remove-Item -Path $responsePath
        return $tags
    }
}

function Get-RepositoryTagDigest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Url,

        [Parameter()]
        [string] $Token
    )
    process {
        $getImageMetadataCommandArguments = @{
            Url = $Url
            Token = $Token
            Option = @(
                "--head",
                "--write-out '%{header_json}'",
                "--out-null",
                "--header 'Accept: application/vnd.docker.distribution.manifest.v2+json'",
                "--header 'Accept: application/vnd.docker.distribution.manifest.list.v2+json'",
                "--header 'Accept: application/vnd.oci.image.index.v1+json'",
                "--header 'Accept: application/vnd.oci.image.manifest.v1+json'"
            )
        }

        $getImageMetadataCommand = New-CurlCommand @getImageMetadataCommandArguments
        $imageMetadataResponse = Invoke-Command -ScriptBlock $getImageMetadataCommand |
            ConvertFrom-Json
        return $imageMetadataResponse |
            Select-Object -ExpandProperty 'docker-content-digest'
    }
}

$newCurlCommandFunction = ${function:New-CurlCommand}.ToString()
$getRepositoryTagDigestFunction = ${function:Get-RepositoryTagDigest}.ToString()

$tagsByDigest = @{}
$tagProperties = @(
    @{ Name = 'Tag'; Expression = { $_ } },
    @{ Name = 'Url'; Expression = { "https://$Registry/v2/$Repository/manifests/$_" } }
)

$registryDefinition = & "$PSScriptRoot/get-registry-definitions.ps1" -Uri $Registry
$token = $null
if ($registryDefinition.Authentication) {
    $token = & "$PSScriptRoot/get-$($registryDefinition.ScriptName)-token.ps1" -Repository $Repository
}

$imageDefinition = & "$PSScriptRoot/get-image-definition.ps1" -Registry $Registry -Repository $Repository

$cacheFilePath = & "$PSScriptRoot/get-remote-digest-cache-location.ps1" -Registry $Registry -Repository $Repository
$cachedTagLookup = New-Object -TypeName System.Collections.Hashtable -ArgumentList ([System.StringComparer]::Ordinal)
(Get-Content -Path $cacheFilePath | ConvertFrom-Json).PSObject.Properties |
    ForEach-Object {
        $digest = $_.Name
        @($_.Value) |
            ForEach-Object {
                $cachedTagLookup.Add($_, $digest)
            }
    }

Get-Tags -Token $token |
    Select-Object -Property $tagProperties |
    ForEach-Object -ThrottleLimit 25 -Parallel {
        $image = $using:imageDefinition
        $tagLookup = $using:cachedTagLookup
        if ($image.ImmutableTagCheck -and
            ($_.Tag | Where-Object { $image.ImmutableTagCheck | Invoke-Expression }) -and
            $tagLookup.ContainsKey($_.Tag)) {
            $digest = $tagLookup[$_.Tag]
        } else {
            ${function:New-CurlCommand} = $using:newCurlCommandFunction
            ${function:Get-RepositoryTagDigest} = $using:getRepositoryTagDigestFunction
            $digest = Get-RepositoryTagDigest -Url $_.Url -Token $using:token
        }

        [pscustomobject]@{
            Tag = $_.Tag
            Digest = $digest
        }
    } |
    Sort-Object -CaseSensitive -Property Digest, Tag |
    ForEach-Object {
        if (-not $tagsByDigest.ContainsKey($_.Digest)) {
            $tagsByDigest[$_.Digest] = @()
        }

        if (@($_.Tag) -contains 'latest') {
            $tagsByDigest['@latest'] = $_.Digest
        }

        $tagsByDigest[$_.Digest] += ,$_.Tag
    }

$cacheDirectoryPath = [System.IO.Path]::GetDirectoryName($cacheFilePath)
New-Item -ItemType Directory -Path $cacheDirectoryPath -ErrorAction SilentlyContinue |
    Out-Null

$tagsByDigest |
    ConvertTo-Json |
    Set-Content -Path $cacheFilePath
