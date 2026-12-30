<#
.SYNOPSIS
Extracts HTTP status code, optional content type, and sanitized error body from a failed request.

.DESCRIPTION
Inspects a PowerShell ErrorRecord thrown by Invoke-RestMethod or Invoke-WebRequest across
Windows PowerShell 5.1 (response stream with deterministic disposal) and PowerShell 7+
(ErrorDetails.Message). Normalizes HTML error responses into concise diagnostic messages.

.PARAMETER ErrorRecord
Caught PowerShell ErrorRecord from a failed HTTP cmdlet call.

.PARAMETER IncludeContentType
When specified, extracts the response Content-Type media type and flags HTML content types.

.PARAMETER HtmlFallbackNoun
Label used in the generic non-titled HTML error message (e.g., 'JSON' or 'file content').
#>
function Read-SnipeitHttpErrorBody {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true)]
        [object]$ErrorRecord,

        [switch]$IncludeContentType,

        [Parameter(Mandatory = $false)]
        [string]$HtmlFallbackNoun = 'JSON'
    )

    $statusCode = $null
    $contentType = ''
    $errResponse = $null

    if ($ErrorRecord.Exception -and $ErrorRecord.Exception.PSObject.Properties['Response'] -and $ErrorRecord.Exception.Response) {
        $errResponse = $ErrorRecord.Exception.Response
        try {
            $statusCode = [int]$errResponse.StatusCode
        }
        catch {
            Write-Debug "Could not extract HTTP status code: $_"
        }
        if ($IncludeContentType) {
            try {
                if ($errResponse.PSObject.Properties['Content'] -and $null -ne $errResponse.Content -and $errResponse.Content.PSObject.Properties['Headers'] -and $null -ne $errResponse.Content.Headers -and $null -ne $errResponse.Content.Headers.ContentType) {
                    $contentType = [string]$errResponse.Content.Headers.ContentType.MediaType
                }
                elseif ($errResponse.PSObject.Properties['ContentType'] -and $null -ne $errResponse.ContentType) {
                    $contentType = [string]$errResponse.ContentType
                }
            }
            catch {
                Write-Debug "Could not extract HTTP Content-Type: $_"
            }
        }
    }

    $responseBody = $null
    if ($script:IsPowerShell7) {
        if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) {
            $responseBody = $ErrorRecord.ErrorDetails.Message
        }
    }
    else {
        $stream = $null
        $reader = $null
        try {
            if ($null -ne $errResponse) {
                $stream = $errResponse.GetResponseStream()
                if ($null -ne $stream) {
                    $reader = [System.IO.StreamReader]::new($stream)
                    $responseBody = $reader.ReadToEnd()
                }
            }
        }
        catch {
            Write-Debug "Could not read error response stream: $_"
        }
        finally {
            if ($null -ne $reader) { $reader.Dispose() }
            if ($null -ne $stream) { $stream.Dispose() }
        }
    }

    $isHtml = $IncludeContentType -and ($contentType -match '(?i)(?:text/html|application/xhtml\+xml)')
    if ($responseBody -match '(?si)<html.*?>.*?<title>(.*?)</title>') {
        $htmlTitle = $matches[1].Trim()
        $responseBody = "Server returned HTML error ($htmlTitle). Please check reverse proxy / server logs."
        $isHtml = $true
    }
    elseif ($responseBody -match '(?si)<html' -or $isHtml) {
        if ($HtmlFallbackNoun -eq 'file content') {
            $responseBody = 'Server returned HTML error response instead of file content. Please check server availability.'
        }
        else {
            $responseBody = "Server returned HTML error response instead of $HtmlFallbackNoun. Please check server availability."
        }
        $isHtml = $true
    }

    return [pscustomobject]@{
        StatusCode   = $statusCode
        ContentType  = $contentType
        ResponseBody = $responseBody
        IsHtml       = $isHtml
    }
}
