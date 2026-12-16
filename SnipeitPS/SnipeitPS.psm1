<#
.DESCRIPTION
PowerShell API for Snipe-IT Asset Management
#>

if (-not ('SnipeitCache' -as [type]) -or -not ('SnipeitSession' -as [type]) -or -not ('SnipeitModelCompleter' -as [type])) {
    $classesRoot = Join-Path -Path $PSScriptRoot -ChildPath 'Classes'
    if ([System.IO.Directory]::Exists($classesRoot)) {
        $orderedClasses = @('SnipeitCache.ps1', 'SnipeitSession.ps1', 'SnipeitCompleters.ps1')
        $loadedClasses = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($className in $orderedClasses) {
            $classPath = [System.IO.Path]::Combine($classesRoot, $className)
            if ([System.IO.File]::Exists($classPath)) {
                . $classPath
                [void]$loadedClasses.Add($classPath)
            }
        }
        $extraClassFiles = [System.Linq.Enumerable]::ToArray([System.IO.Directory]::EnumerateFiles($classesRoot, '*.ps1'))
        [System.Array]::Sort($extraClassFiles, [System.StringComparer]::OrdinalIgnoreCase)
        foreach ($extraClass in $extraClassFiles) {
            if ($loadedClasses.Add($extraClass)) {
                . $extraClass
            }
        }
    }
}

$sourceBuffer = [System.Text.StringBuilder]::new(524288)
foreach ($folder in @('Private', 'Public')) {
    $folderPath = [System.IO.Path]::Combine($PSScriptRoot, $folder)
    if ([System.IO.Directory]::Exists($folderPath)) {
        $scriptFiles = [System.Linq.Enumerable]::ToArray([System.IO.Directory]::EnumerateFiles($folderPath, '*.ps1'))
        [System.Array]::Sort($scriptFiles, [System.StringComparer]::OrdinalIgnoreCase)
        foreach ($scriptFile in $scriptFiles) {
            [void]$sourceBuffer.AppendLine([System.IO.File]::ReadAllText($scriptFile))
        }
    }
}
if ($sourceBuffer.Length -gt 0) {
    . ([scriptblock]::Create($sourceBuffer.ToString()))
}

$moduleInfo = $ExecutionContext.SessionState.Module
if ($null -ne $moduleInfo -and $null -ne $moduleInfo.Version -and $moduleInfo.Version.ToString() -ne '0.0') {
    $script:SnipeitModuleVersion = $moduleInfo.Version.ToString()
}
else {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath 'SnipeitPS.psd1'
    $manifestRaw = [System.IO.File]::ReadAllText($manifestPath)
    if ($manifestRaw -match "ModuleVersion\s*=\s*['""]([^'""]+)['""]") {
        $script:SnipeitModuleVersion = $Matches[1]
    }
    else {
        $script:SnipeitModuleVersion = '0.0.0'
    }
}

Set-SnipeitAlias

$SnipeitPSSession = [ordered]@{
    'url'               = $null
    'apiKey'            = $null
    'throttleLimit'     = 0
    'throttleThreshold' = 0
    'throttleMode'      = $null
    'throttlePeriod'    = 0
    'throttledRequests' = [System.Collections.Generic.Queue[long]]::new()
}
New-Variable -Name SnipeitPSSession -Value $SnipeitPSSession -Scope Script -Force
$script:IsPowerShell7 = $PSVersionTable.PSVersion -ge '7.0'
$script:SnipeitApiPrefix = '/api/v1'
$script:SnipeitWebSessionPool = [System.Threading.ThreadLocal[System.Collections.Generic.Dictionary[string, object]]]::new()

$ExecutionContext.SessionState.Module.OnRemove = {
    if ($script:SnipeitPSSession -is [System.Collections.IDictionary]) {
        $script:SnipeitPSSession.Clear()
    }
    if ($null -ne $script:SnipeitWebSessionPool) {
        try {
            if ($null -ne $script:SnipeitWebSessionPool.Value) {
                $script:SnipeitWebSessionPool.Value.Clear()
            }
        }
        catch [System.ObjectDisposedException] {
            $null = $_
        }
        $script:SnipeitWebSessionPool.Dispose()
        $script:SnipeitWebSessionPool = $null
    }
    [SnipeitCache]::Clear()
}
