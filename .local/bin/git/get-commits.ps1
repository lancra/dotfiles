<#
.SYNOPSIS
Parses Git commit history into structured objects.

.DESCRIPTION
Streams commits from a single `git log` invocation using ASCII Unit Separator
(0x1F) and Record Separator (0x1E) control characters to delimit fields safely.
Each emitted Commit separates the commit hash, subject, author, committer, body,
(with the footer block stripped), raw footer lines, and Git-parsed unfolded
trailers.

.PARAMETER RevisionRange
One or more Git revisions or revision ranges (such as `main..HEAD` or a commit
SHA) passed to `git log`. When omitted, Git defaults to the history reachable
from `HEAD`.

.PARAMETER Path
Path to the target Git repository. When omitted, `git` runs against the current
working directory.

.PARAMETER Count
Maximum number of commits to retrieve. Must be a positive integer.

.PARAMETER TrailerSeparator
One or more characters recognized as key-value separators for commit trailers.
Defaults to `':'`.

.PARAMETER NoMerges
Excludes merge commits from the output.
#>

using namespace System.Collections.Generic
using namespace System.Text

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateNotNullOrEmpty()]
    [string[]] $RevisionRange,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string] $Path,

    [Parameter()]
    [ValidateRange(1, [int]::MaxValue)]
    [int] $Count,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [char[]] $TrailerSeparator = ':',

    [switch] $NoMerges
)

class CommitTrailer {
    [string] $Key
    [string] $Value

    CommitTrailer([string] $key, [string] $value) {
        $this.Key = $key
        $this.Value = $value
    }

    [string] ToString() {
        return "$($this.Key): $($this.Value)"
    }
}

class CommitPerson {
    [string] $Name
    [string] $Email
    [System.DateTimeOffset] $Date

    CommitPerson([string] $name, [string] $email, [System.DateTimeOffset] $date) {
        $this.Name = $name
        $this.Email = $email
        $this.Date = $date
    }

    [string] ToString() {
        return "$($this.Name) <$($this.Email)> $($this.Date.ToString('yyyy-MM-ddTHH:mm:sszzz'))"
    }
}

class Commit {
    static [char] $UnitSeparator = [char]0x1f
    static [char] $RecordSeparator = [char]0x1e

    [string] $Id
    [string] $Subject
    [CommitPerson] $Author
    [CommitPerson] $Committer
    [string[]] $Body
    [string[]] $Footer
    [CommitTrailer[]] $Trailers

    Commit(
        [string] $id,
        [string] $subject,
        [CommitPerson] $author,
        [CommitPerson] $committer,
        [string[]] $body,
        [string[]] $footer,
        [CommitTrailer[]] $trailers) {
        $this.Id = $id
        $this.Subject = $subject
        $this.Author = $author
        $this.Committer = $committer
        $this.Body = $body
        $this.Footer = $footer
        $this.Trailers = $trailers
    }

    [string] ToString() {
        $builder = [StringBuilder]::new()
        [void]$builder.Append($this.Subject)

        if ($this.Body.Count -gt 0) {
            [void]$builder.Append("`n")
            foreach ($line in $this.Body) {
                [void]$builder.Append("`n")
                [void]$builder.Append($line)
            }
        }

        if ($this.Footer.Count -gt 0) {
            [void]$builder.Append("`n")
            foreach ($line in $this.Footer) {
                [void]$builder.Append("`n")
                [void]$builder.Append($line)
            }
        }

        [void]$builder.Append("`n")
        return $builder.ToString()
    }
}

function New-LogFormatString {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    process {
        $tokenCharacterFormat = '%x{0:x2}'
        $unitSeparatorToken = $tokenCharacterFormat -f [int][Commit]::UnitSeparator
        $recordSeparatorToken = $tokenCharacterFormat -f [int][Commit]::RecordSeparator

        $logFormatTokens = [ordered]@{
            CommitHash = '%H'
            Subject = '%s'
            AuthorName = '%aN'
            AuthorEmail = '%aE'
            AuthorDate = '%aI'
            CommitterName = '%cN'
            CommitterEmail = '%cE'
            CommitterDate = '%cI'
            BodyStart = $unitSeparatorToken
            Body = '%b'
            FooterStart = $unitSeparatorToken
            Footer = '%(trailers)'
            TrailersStart = $unitSeparatorToken
            Trailers = '%(trailers:only,unfold)'
            CommitEnd = $recordSeparatorToken
        }

        $newlineToken = '%n'
        return "--format=$($logFormatTokens.Values -join $newlineToken)"
    }
}

$gitLogArguments = [List[string]]@('--no-pager')

if ($PSBoundParameters.ContainsKey('Path')) {
    $gitLogArguments.Add('-C')
    $gitLogArguments.Add($Path)
}

$gitLogArguments.Add('-c')
$gitLogArguments.Add("trailer.separators=$($TrailerSeparator -join '')")

$gitLogArguments.Add('log')
$gitLogArguments.Add((New-LogFormatString))

if ($PSBoundParameters.ContainsKey('Count')) {
    $gitLogArguments.Add('--max-count')
    $gitLogArguments.Add($Count.ToString())
}

if ($NoMerges) {
    $gitLogArguments.Add('--no-merges')
}

if ($PSBoundParameters.ContainsKey('RevisionRange')) {
    $RevisionRange |
        ForEach-Object {
            $gitLogArguments.Add($_)
        }
}

enum LineState {
    Id
    Subject
    AuthorName
    AuthorEmail
    AuthorDate
    CommitterName
    CommitterEmail
    CommitterDate
    Body
    Footer
    Trailers
}

& git @gitLogArguments | & {
    begin {
        $state = [LineState]::Id
    }
    process {
        $line = $_

        if ($line.Length -eq 1) {
            if ($line[0] -eq [Commit]::RecordSeparator) {
                # Trim trailing blank lines produced by %b + %n
                while ($body.Count -gt 0 -and -not $body[-1]) {
                    $body.RemoveAt($body.Count - 1)
                }

                # Strip the raw footer lines from the end of the body
                if ($footer.Count -gt 0) {
                    $keepCount = [Math]::Max(0, $body.Count - $footer.Count)
                    $body.RemoveRange($keepCount, $body.Count - $keepCount)

                    # Trim the blank line that separated the body from the footer
                    while ($body.Count -gt 0 -and -not $body[-1]) {
                        $body.RemoveAt($body.Count - 1)
                    }
                }

                $state = [LineState]::Id
                $author = [CommitPerson]::new($authorName, $authorEmail, $authorDate)
                $committer = [CommitPerson]::new($committerName, $committerEmail, $committerDate)
                return [Commit]::new($id, $subject, $author, $committer, $body, $footer, $trailers)
            }

            if ($line[0] -eq [Commit]::UnitSeparator) {
                $state = switch ($state) {
                    ([LineState]::CommitterDate) { [LineState]::Body }
                    ([LineState]::Body) { [LineState]::Footer }
                    ([LineState]::Footer) { [LineState]::Trailers }
                }

                return
            }
        }

        switch ($state) {
            ([LineState]::Id) {
                $id = $line
                $body = [List[string]]::new()
                $footer = [List[string]]::new()
                $trailers = [List[CommitTrailer]]::new()
                $state = [LineState]::Subject
            }
            ([LineState]::Subject) {
                $subject = $line
                $state = [LineState]::AuthorName
            }
            ([LineState]::AuthorName) {
                $authorName = $line
                $state = [LineState]::AuthorEmail
            }
            ([LineState]::AuthorEmail) {
                $authorEmail = $line
                $state = [LineState]::AuthorDate
            }
            ([LineState]::AuthorDate) {
                $authorDate = [System.DateTimeOffset]::Parse($line)
                $state = [LineState]::CommitterName
            }
            ([LineState]::CommitterName) {
                $committerName = $line
                $state = [LineState]::CommitterEmail
            }
            ([LineState]::CommitterEmail) {
                $committerEmail = $line
                $state = [LineState]::CommitterDate
            }
            ([LineState]::CommitterDate) {
                $committerDate = [System.DateTimeOffset]::Parse($line)
            }
            ([LineState]::Body) {
                $body.Add($line)
            }
            ([LineState]::Footer) {
                if ($line) {
                    $footer.Add($line)
                }
            }
            ([LineState]::Trailers) {
                if (-not $line) {
                    return
                }

                $trailerSeparatorIndex = $line.IndexOfAny($TrailerSeparator)
                if ($trailerSeparatorIndex -gt 0) {
                    $trailers.Add([CommitTrailer]::new(
                        $line.Substring(0, $trailerSeparatorIndex),
                        $line.Substring($trailerSeparatorIndex + 1).TrimStart()
                    ))
                }
            }
        }
    }
}
