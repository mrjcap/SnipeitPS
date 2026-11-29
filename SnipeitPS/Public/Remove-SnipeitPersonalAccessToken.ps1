<#
.SYNOPSIS
Revokes a personal access token for the authenticated user.

.DESCRIPTION
Revokes an active personal access token by string ID via DELETE /api/v1/account/personal-access-tokens/{tokenId}.
Returns no output on success (HTTP 204 No Content).

.PARAMETER tokenId
Opaque string identifier of the token to revoke.

.PARAMETER Session
Optional custom SnipeitSession instance.

.PARAMETER SkipPreFlight
Skips pre-flight verification via Get-SnipeitPersonalAccessToken confirming tokenId is an active personal access token (not an OAuth session token).

.OUTPUTS
None

.EXAMPLE
Remove-SnipeitPersonalAccessToken -tokenId "abc123def456"
#>
function Remove-SnipeitPersonalAccessToken {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = 'High'
    )]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
        [ValidateNotNullOrEmpty()]
        [Alias('id')]
        [string]$tokenId,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [switch]$SkipPreFlight
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {
        if ($PSCmdlet.ShouldProcess("Personal Access Token ID $tokenId", $MyInvocation.MyCommand.Name)) {
            if (-not $SkipPreFlight) {
                $activeTokens = @(Get-SnipeitPersonalAccessToken -Session $Session -ErrorAction Stop)
                $foundPat = $false
                foreach ($token in $activeTokens) {
                    if ($null -eq $token) { continue }
                    $candidateId = if ($token -is [System.Collections.IDictionary] -and $token.Contains('id')) {
                        [string]$token['id']
                    } elseif ($null -ne $token.PSObject.Properties['id']) {
                        [string]$token.id
                    } else {
                        $null
                    }
                    if ($candidateId -ceq $tokenId) {
                        $foundPat = $true
                        break
                    }
                }
                if (-not $foundPat) {
                    throw [System.InvalidOperationException]::new("Token ID '$tokenId' was not found among active personal access tokens. To revoke an OAuth or session token, use Revoke-SnipeitCurrentToken, or pass -SkipPreFlight to bypass.")
                }
            }
            $Parameters = @{
                Route       = "$script:SnipeitApiPrefix/account/personal-access-tokens/{tokenId}"
                RouteTokens = @{ tokenId = $tokenId }
                Method      = 'Delete'
                Session     = $Session
            }

            $null = Invoke-SnipeitMethod @Parameters
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
