function Save-SnipeitApiFile {
    [CmdletBinding()]
    [OutputType('SnipeitPS.FileDownload')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Uri,

        [Parameter(Mandatory = $true)]
        [string]$OutFile,

        [Parameter(Mandatory = $false)]
        [string]$EntityType,

        [Parameter(Mandatory = $false)]
        [int]$Id,

        [Parameter(Mandatory = $false)]
        [int]$FileId,

        [Parameter(Mandatory = $false)]
        [switch]$Force,

        [Parameter(Mandatory = $false)]
        [object]$Session
    )

    $parsedUri = $null
    if (-not [System.Uri]::TryCreate($Uri, [System.UriKind]::Absolute, [ref]$parsedUri) -or
        $parsedUri.Scheme -ne 'https') {
        throw [System.ArgumentException]::new('Download URI must be an absolute HTTPS URL.', 'Uri')
    }

    $activeSession = if ($null -ne $Session) { $Session } else { $script:SnipeitPSSession }

    $sessApiKey = if ($activeSession -is [System.Collections.IDictionary]) { $activeSession['apiKey'] } else { $activeSession.ApiKey }
    if ($null -eq $sessApiKey) {
        throw "Please use Connect-SnipeitPS to set up a connection before any other commands."
    }

    if ($sessApiKey -is [System.Security.SecureString]) {
        if ($script:IsPowerShell7) {
            $Token = ConvertFrom-SecureString -SecureString $sessApiKey -AsPlainText
        } else {
            $Token = (New-Object System.Management.Automation.PSCredential("user", $sessApiKey)).GetNetworkCredential().Password
        }
    } else {
        $Token = [string]$sessApiKey
    }

    $resolvedOutFile = if ([System.IO.Path]::IsPathRooted($OutFile)) {
        $OutFile
    } else {
        [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $OutFile))
    }

    $outDir = [System.IO.Path]::GetDirectoryName($resolvedOutFile)
    if (-not (Test-Path -LiteralPath $outDir -PathType Container)) {
        throw [System.IO.DirectoryNotFoundException]::new("Target directory '$outDir' does not exist.")
    }

    if ((Test-Path -LiteralPath $resolvedOutFile -PathType Leaf) -and -not $Force) {
        throw [System.IO.IOException]::new("File '$resolvedOutFile' already exists. Use -Force to overwrite.")
    }

    $tempFile = [System.IO.Path]::Combine($outDir, ".tmp_$([System.Guid]::NewGuid().ToString('N'))")

    $headers = @{
        'Authorization' = "Bearer $Token"
        'Accept'        = '*/*'
        'User-Agent'    = "SnipeitPS/$script:SnipeitModuleVersion"
    }

    $splat = @{
        Uri                = $Uri
        Method             = 'GET'
        Headers            = $headers
        OutFile            = $tempFile
        UseBasicParsing    = $true
        MaximumRedirection = 0
        ErrorAction        = 'Stop'
    }

    $tLimit = if ($activeSession -is [System.Collections.IDictionary]) { [int]$activeSession['throttleLimit'] } else { [int]$activeSession.ThrottleLimit }
    $tPeriod = if ($activeSession -is [System.Collections.IDictionary]) { [int]$activeSession['throttlePeriod'] } else { [int]$activeSession.ThrottlePeriod }
    $tMode = if ($activeSession -is [System.Collections.IDictionary]) { [string]$activeSession['throttleMode'] } else { [string]$activeSession.ThrottleMode }
    $tThreshold = if ($activeSession -is [System.Collections.IDictionary]) { [int]$activeSession['throttleThreshold'] } else { [int]$activeSession.ThrottleThreshold }

    if ($tLimit -gt 0) {
        $periodTicks = [long]$tPeriod * 10000L
        $nowFileTime = (Get-Date).ToFileTime()
        $cutoff = $nowFileTime - $periodTicks

        $sessionLock = if ($activeSession -is [System.Collections.IDictionary] -and $null -ne $activeSession.SyncRoot) {
            $activeSession.SyncRoot
        } else {
            $activeSession
        }

        $naptime = 0L
        [System.Threading.Monitor]::Enter($sessionLock)
        try {
            if ($activeSession -is [System.Collections.IDictionary]) {
                $queue = $activeSession['throttledRequests']
            } else {
                $queue = $activeSession.ThrottledRequests
            }

            if ($null -eq $queue -or $queue -isnot [System.Collections.Generic.Queue[long]]) {
                $existing = if ($null -ne $queue) { [long[]]$queue } else { [long[]]@() }
                if ($existing.Length -gt 1) {
                    [System.Array]::Sort($existing)
                }
                $queue = [System.Collections.Generic.Queue[long]]::new()
                foreach ($t in $existing) {
                    if ($t -gt $cutoff) {
                        $queue.Enqueue($t)
                    }
                }
                if ($activeSession -is [System.Collections.IDictionary]) {
                    $activeSession['throttledRequests'] = $queue
                } else {
                    $activeSession.ThrottledRequests = $queue
                }
            }

            [System.Threading.Monitor]::Enter($queue)
            try {
                while ($queue.Count -gt 0 -and $queue.Peek() -le $cutoff) {
                    [void]$queue.Dequeue()
                }

                $reqCount = $queue.Count
                switch ($tMode) {
                    "Burst" {
                        if ($reqCount -ge $tLimit -and $reqCount -gt 0) {
                            $items = $queue.ToArray()
                            if ($items.Length -gt 1) {
                                [System.Array]::Sort($items)
                            }
                            $anchor = $items[$reqCount - $tLimit]
                            $targetTime = $anchor + $periodTicks
                            if ($targetTime -gt $nowFileTime) {
                                $naptime = [Math]::Max(1L, [long][Math]::Ceiling(($targetTime - $nowFileTime) / 10000.0))
                            }
                        }
                    }
                    "Constant" {
                        $lastTime = if ($activeSession -is [System.Collections.IDictionary]) { [long]$activeSession['lastRequestFileTime'] } else { [long]$activeSession.LastRequestFileTime }
                        if ($lastTime -gt 0 -and $tLimit -gt 0) {
                            $intervalTicks = [long][Math]::Round($periodTicks / [double]$tLimit)
                            $targetTime = $lastTime + $intervalTicks
                            if ($targetTime -gt $nowFileTime) {
                                $naptime = [Math]::Max(1L, [long][Math]::Ceiling(($targetTime - $nowFileTime) / 10000.0))
                            }
                        }
                    }
                    "Adaptive" {
                        $unThrottledRequests = $tLimit * ($tThreshold / 100)
                        if ($reqCount -ge $tLimit -and $reqCount -gt 0) {
                            $items = $queue.ToArray()
                            if ($items.Length -gt 1) {
                                [System.Array]::Sort($items)
                            }
                            $anchor = $items[$reqCount - $tLimit]
                            $targetTime = $anchor + $periodTicks
                            if ($targetTime -gt $nowFileTime) {
                                $naptime = [Math]::Max(1L, [long][Math]::Ceiling(($targetTime - $nowFileTime) / 10000.0))
                            }
                        } elseif ($reqCount -ge $unThrottledRequests -and $reqCount -gt 0) {
                            $oldest = $queue.Peek()
                            $elapsedMs = [Math]::Round(($nowFileTime - $oldest) / 10000.0)
                            $remainingPeriodMs = [Math]::Max(0.0, ($tPeriod - $elapsedMs))
                            $remaining = $tLimit - $reqCount
                            if ($remaining -lt 1) { $remaining = 1 }
                            $naptime = [long][Math]::Round($remainingPeriodMs / $remaining)
                        }
                    }
                }
                $scheduledTime = $nowFileTime + ($naptime * 10000L)
                $queue.Enqueue($scheduledTime)
                if ($activeSession -is [System.Collections.IDictionary]) {
                    $activeSession['lastRequestFileTime'] = $scheduledTime
                } else {
                    $activeSession.LastRequestFileTime = $scheduledTime
                }
            } finally {
                [System.Threading.Monitor]::Exit($queue)
            }
        } finally {
            [System.Threading.Monitor]::Exit($sessionLock)
        }

        if ($naptime -gt 0) {
            $safeNap = [int][Math]::Min([int]::MaxValue, [Math]::Max(0L, $naptime))
            Start-Sleep -Milliseconds $safeNap
        }
    }

    $response = $null
    try {
        $response = Invoke-WebRequest @splat

        if (-not (Test-Path -LiteralPath $tempFile -PathType Leaf)) {
            throw [System.IO.FileNotFoundException]::new("Downloaded temporary file was not created.", $tempFile)
        }

        $fi = [System.IO.FileInfo]::new($tempFile)
        $isErrorEnvelope = $false
        $errMsg = $null
        if ($fi.Length -gt 0 -and $fi.Length -lt 8192) {
            try {
                $text = [System.IO.File]::ReadAllText($tempFile, [System.Text.Encoding]::UTF8)
                if ($text.TrimStart().StartsWith('{')) {
                    $parsed = $text | ConvertFrom-Json -ErrorAction SilentlyContinue
                    if ($null -ne $parsed -and $parsed.status -eq 'error') {
                        $isErrorEnvelope = $true
                        $errMsg = if ($parsed.messages) {
                            if ($parsed.messages -is [string]) {
                                $parsed.messages
                            } else {
                                ($parsed.messages.PSObject.Properties | ForEach-Object { "$($_.Name): $($_.Value)" }) -join '; '
                            }
                        } else {
                            "Snipe-IT API returned error for file download."
                        }
                    }
                }
            } catch {
                Write-Debug "Binary content that cannot parse as JSON is valid attachment data: $_"
            }
        }

        if ($isErrorEnvelope) {
            Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
            $err = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($errMsg),
                'SnipeitApiError',
                [System.Management.Automation.ErrorCategory]::InvalidResult,
                @{ Uri = $Uri; OutFile = $resolvedOutFile }
            )
            $PSCmdlet.ThrowTerminatingError($err)
        }

        if ($Force -and (Test-Path -LiteralPath $resolvedOutFile -PathType Leaf)) {
            [System.IO.File]::Replace($tempFile, $resolvedOutFile, [System.Management.Automation.Language.NullString]::Value)
        } else {
            [System.IO.File]::Move($tempFile, $resolvedOutFile)
        }

        $contentType = 'application/octet-stream'
        if ($null -ne $response -and $null -ne $response.Headers) {
            if ($response.Headers -is [System.Collections.IDictionary] -and $response.Headers.Contains('Content-Type')) {
                $contentType = [string]$response.Headers['Content-Type']
            } elseif ($null -ne $response.Headers['Content-Type']) {
                $contentType = [string]$response.Headers['Content-Type']
            }
        }

        $downloadLength = (Get-Item -LiteralPath $resolvedOutFile).Length

        return [pscustomobject]@{
            PSTypeName  = 'SnipeitPS.FileDownload'
            EntityType  = $EntityType
            Id          = $Id
            FileId      = $FileId
            Path        = $resolvedOutFile
            Length      = $downloadLength
            ContentType = $contentType
        }
    } finally {
        if (Test-Path -LiteralPath $tempFile) {
            Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
        }
    }
}
