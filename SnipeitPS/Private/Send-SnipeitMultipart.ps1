function Send-SnipeitMultipart {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Uri,

        [Parameter(Mandatory = $false)]
        [object[]]$Files,

        [Parameter(Mandatory = $false)]
        [hashtable]$Fields,

        [Parameter(Mandatory = $false)]
        [string]$FileFieldName = 'file[]',

        [Parameter(Mandatory = $false)]
        [object]$Session,

        [Parameter(Mandatory = $false)]
        [string]$Method = 'POST',

        [Parameter(Mandatory = $false)]
        [ValidateSet('StandardEnvelope', 'RowsTotal', 'Select2', 'DirectArray', 'DirectObject', 'ScalarText', 'NoContent', 'ImportResult', 'RawData')]
        [string]$ResponseKind = 'DirectObject',

        [Parameter(Mandatory = $false)]
        [string]$ResultTypeName,

        [switch]$PreserveResponse,

        [switch]$LegacyErrors
    )

    $resolvedFiles = [System.Collections.Generic.List[string]]::new()
    if ($null -ne $Files) {
        foreach ($fileItem in $Files) {
            $filePath = if ($fileItem -is [System.IO.FileInfo]) { $fileItem.FullName } else { [string]$fileItem }
            if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
                throw [System.IO.FileNotFoundException]::new("File '$filePath' does not exist.", $filePath)
            }
            $resolvedFiles.Add((Resolve-Path -LiteralPath $filePath).Path)
        }
    }

    $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session -RequireCredentials

    $boundary = "---------------------------$([System.Guid]::NewGuid().ToString('N'))"
    $crlf = "`r`n"
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)

    $tempPath = [System.IO.Path]::GetTempFileName()
    $bodyStream = $null
    try {
        $bodyStream = [System.IO.FileStream]::new(
            $tempPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::Read, 81920, [System.IO.FileOptions]::DeleteOnClose)
        $writeString = {
            param([string]$text)
            $bytes = $utf8NoBom.GetBytes($text)
            $bodyStream.Write($bytes, 0, $bytes.Length)
        }

        $escapeDispositionValue = {
            param([string]$value)
            if ($null -eq $value) { return '' }
            return $value.Replace([string][char]0, '').Replace("`r", '%0D').Replace("`n", '%0A').Replace('"', '%22')
        }

        if ($null -ne $Fields) {
            foreach ($key in $Fields.Keys) {
                $val = $Fields[$key]
                if ($null -ne $val) {
                    $safeKey = & $escapeDispositionValue ([string]$key)
                    & $writeString "--$boundary$crlf"
                    & $writeString "Content-Disposition: form-data; name=`"$safeKey`"$crlf$crlf"
                    & $writeString "$val$crlf"
                }
            }
        }

        $safeFileFieldName = & $escapeDispositionValue $FileFieldName
        foreach ($file in $resolvedFiles) {
            $fileName = & $escapeDispositionValue ([System.IO.Path]::GetFileName($file))
            & $writeString "--$boundary$crlf"
            & $writeString "Content-Disposition: form-data; name=`"$safeFileFieldName`"; filename=`"$fileName`"$crlf"
            & $writeString "Content-Type: application/octet-stream$crlf$crlf"

            $fs = [System.IO.File]::OpenRead($file)
            try {
                $fs.CopyTo($bodyStream)
            }
            finally {
                $fs.Dispose()
            }
            & $writeString "$crlf"
        }

        & $writeString "--$boundary--$crlf"

        $bodyStream.Position = 0
        $req = @{
            Uri     = $Uri
            Method  = $Method
            Headers = @{
                'Content-Type' = "multipart/form-data; boundary=$boundary"
            }
            Body    = $bodyStream
        }

        $response = Invoke-SnipeitHttpRequest -Request $req -Session $effectiveSession -LegacyErrors:$LegacyErrors
        if ($PreserveResponse) {
            return $response
        }
        $convertArgs = @{
            Response     = $response
            ResponseKind = $ResponseKind
        }
        if (-not [string]::IsNullOrWhiteSpace($ResultTypeName)) {
            $convertArgs['ResultTypeName'] = $ResultTypeName
        }
        return (ConvertFrom-SnipeitApiResponse @convertArgs)
    }
    finally {
        if ($null -ne $bodyStream) { $bodyStream.Dispose() }
        if (Test-Path -LiteralPath $tempPath) { Remove-Item -LiteralPath $tempPath -Force }
    }
}
