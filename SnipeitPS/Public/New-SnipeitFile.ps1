<#
.SYNOPSIS
Uploads a file attachment to an entity in Snipe-IT.

.DESCRIPTION
Attaches one or more files to an allowlisted Snipe-IT entity using multipart/form-data upload.
Preserves raw binary bytes and Unicode filenames.
Note: files uploaded with EntityType 'audits' cannot be deleted via the Snipe-IT REST API because
Snipe-IT omits 'audits' from its DELETE route allowlist.

.PARAMETER EntityType
The type of object to upload files to. Supported types:
accessories, audits, assets, components, consumables, hardware, licenses, locations,
maintenances, models, suppliers, users, companies, departments.

.PARAMETER id
The ID of the parent entity to attach files to.

.PARAMETER File
Path(s) or FileInfo object(s) of the file(s) to upload.

.PARAMETER notes
Optional notes associated with the uploaded file(s).

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS
System.Management.Automation.PSCustomObject

.EXAMPLE
New-SnipeitFile -EntityType 'hardware' -id 100 -File 'C:\Docs\manual.pdf' -notes 'Hardware manual'
#>
function New-SnipeitFile {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [ValidateSet('accessories', 'audits', 'assets', 'components', 'consumables', 'hardware', 'licenses', 'locations', 'maintenances', 'models', 'suppliers', 'users', 'companies', 'departments')]
        [string]$EntityType,

        [Parameter(Mandatory = $true, Position = 1, ValueFromPipelineByPropertyName = $true)]
        [int]$id,

        [Parameter(Mandatory = $true, Position = 2)]
        [Alias('Files')]
        [object[]]$File,

        [Parameter(Mandatory = $false)]
        [string]$notes,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {
        $resolvedFiles = [System.Collections.Generic.List[string]]::new()
        foreach ($item in $File) {
            $path = if ($item -is [System.IO.FileInfo]) { $item.FullName } else { [string]$item }
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                throw [System.IO.FileNotFoundException]::new("Cannot find path '$path' because it does not exist.", $path)
            }
            $resolvedFiles.Add((Resolve-Path -LiteralPath $path).Path)
        }

        if ($PSCmdlet.ShouldProcess("Upload file(s) to $EntityType $id", "Upload file")) {
            $activeSession = if ($null -ne $Session) { $Session } else { $script:SnipeitPSSession }
            $sessUrl = if ($activeSession -is [System.Collections.IDictionary]) {
                if ($activeSession.Contains('legacyUrl') -and -not [string]::IsNullOrWhiteSpace([string]$activeSession['legacyUrl'])) {
                    $activeSession['legacyUrl']
                } else {
                    $activeSession['url']
                }
            } else {
                $activeSession.Url
            }
            if ([string]::IsNullOrWhiteSpace([string]$sessUrl)) {
                throw "Please use Connect-SnipeitPS to set up a connection before any other commands."
            }
            $canonicalEntityType = $EntityType.ToLowerInvariant()
            if ($canonicalEntityType -eq 'users' -and $env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                $userTrashedOrMissing = $false
                $userCheckDetail = $null
                try {
                    $targetUser = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/users/{id}" -PathParameter @{ id = $id } -Method GET -Session $Session -ErrorAction Stop
                    if ($null -eq $targetUser) {
                        $userTrashedOrMissing = $true
                        $userCheckDetail = "User ID $id could not be found."
                    } else {
                        $deletedAt = if ($targetUser -is [System.Collections.IDictionary] -and $targetUser.Contains('deleted_at')) { $targetUser['deleted_at'] }
                        elseif ($null -ne $targetUser.PSObject.Properties['deleted_at']) { $targetUser.deleted_at }
                        else { $null }
                        if ($null -ne $deletedAt -and -not ($deletedAt -is [string] -and [string]::IsNullOrWhiteSpace($deletedAt))) {
                            $userTrashedOrMissing = $true
                            $userCheckDetail = "User ID $id is soft-deleted."
                        }
                    }
                } catch {
                    $errRecord = if ($_.Exception -is [System.Management.Automation.ActionPreferenceStopException]) { $_.Exception.ErrorRecord } else { $_ }
                    $errText = [string]$errRecord.Exception.Message
                    $targetObj = $errRecord.TargetObject
                    $targetStatusCode = $null
                    if ($targetObj -is [System.Collections.IDictionary] -and $targetObj.Contains('StatusCode')) {
                        $targetStatusCode = $targetObj['StatusCode']
                    } elseif ($null -ne $targetObj -and $null -ne $targetObj.PSObject.Properties['StatusCode']) {
                        $targetStatusCode = $targetObj.StatusCode
                    } elseif ($errText -match '(?i)\bHTTP\s+(\d{3})\b') {
                        $targetStatusCode = [int]$Matches[1]
                    }
                    $isNotFound = if ($null -ne $targetStatusCode) {
                        $targetStatusCode -eq 404
                    } else {
                        $errText -match '(?i)\b404\b|does not exist|not found|user_not_found'
                    }
                    if ($isNotFound) {
                        $userTrashedOrMissing = $true
                        $userCheckDetail = "User ID $id does not exist or is soft-deleted ($errText)."
                    } else {
                        throw
                    }
                }
                if ($userTrashedOrMissing) {
                    throw [System.InvalidOperationException]::new("$userCheckDetail Uploading files to a soft-deleted user hides them from show and delete endpoints under FMCS on unpatched servers. Restore the user first or set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
                }
            }
            $baseUri = ([string]$sessUrl).Trim().TrimEnd('/')
            $resolvedPath = Resolve-SnipeitRoute -Route "$script:SnipeitApiPrefix/{object_type}/{id}/files" -PathParameter @{
                object_type = $canonicalEntityType
                id          = $id
            }
            $uploadUri = "$baseUri$resolvedPath"

            $fields = @{}
            if ($PSBoundParameters.ContainsKey('notes') -and $null -ne $notes) {
                $fields['notes'] = $notes
            }

            $uploadResult = Send-SnipeitMultipart -Uri $uploadUri `
                                                  -Files $resolvedFiles.ToArray() `
                                                  -Fields $fields `
                                                  -FileFieldName 'file[]' `
                                                  -Session $Session
            Test-SnipeitUploadResult -Result $uploadResult -EntityType $canonicalEntityType -ExpectedCount $resolvedFiles.Count
            $uploadResult
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
