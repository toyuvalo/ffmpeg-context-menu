# Test-UninstallAndLauncher.ps1
# Unit tests for:
#   1. uninstall.ps1 uses -LiteralPath on HKCU:\Software\Classes\*\shell\... (no wildcard expansion)
#   2. FFmpegConvertLauncher.cs unique GUID batch list filenames
#   3. install.ps1 copies ffmpeg-convert.ps1 next to FFmpegConvert.exe
#   4. Version parity across ffmpeg-convert.ps1, FFmpegConvert.iss, FFmpegConvertLauncher.cs
# Run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-UninstallAndLauncher.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

$passed = 0
$failed = 0
function Assert-True {
    param([bool]$Cond, [string]$Msg)
    if ($Cond) {
        Write-Host "PASS $Msg"
        $script:passed++
    } else {
        Write-Host "FAIL $Msg"
        $script:failed++
    }
}

# 1. Load Remove-FFmpegContextMenuKeys from uninstall.ps1 and run with strict mocked cmdlets
$uninstallPath = Join-Path $root 'uninstall.ps1'
$uAst = [System.Management.Automation.Language.Parser]::ParseFile($uninstallPath, [ref]$null, [ref]$null)
$fn = $uAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Remove-FFmpegContextMenuKeys' }, $true) | Select-Object -First 1
Assert-True ($null -ne $fn) "Remove-FFmpegContextMenuKeys function exists in uninstall.ps1"

# Static AST check: every Test-Path and Remove-Item in uninstall.ps1 must pass -LiteralPath and never -Path
$uCmds = $uAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) |
    Where-Object { $_.GetCommandName() -in @('Test-Path', 'Remove-Item') }
Assert-True ($uCmds.Count -ge 2) "uninstall.ps1 invokes Test-Path and Remove-Item ($($uCmds.Count) calls)"
$allLiteral = $true
foreach ($c in $uCmds) {
    $params = @($c.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName })
    if (($params -notcontains 'LiteralPath') -or ($params -contains 'Path')) {
        Write-Host "  BAD CALL: $($c.Extent.Text)"
        $allLiteral = $false
    }
}
Assert-True $allLiteral "Every Test-Path / Remove-Item in uninstall.ps1 uses -LiteralPath (never -Path)"

# Runtime mock check: executing Remove-FFmpegContextMenuKeys must pass -LiteralPath for *\shell key
if ($fn) {
    . ([scriptblock]::Create($fn.Extent.Text))
    $testPathCalls = New-Object System.Collections.Generic.List[string]
    $removeItemCalls = New-Object System.Collections.Generic.List[string]
    $badCalls = New-Object System.Collections.Generic.List[string]

    $removedCount = & {
        function Test-Path {
            param([string]$Path, [string]$LiteralPath)
            if ($PSBoundParameters.ContainsKey('LiteralPath')) {
                $testPathCalls.Add($LiteralPath)
                return $true
            }
            $badCalls.Add("Test-Path without -LiteralPath: $Path")
            return $false
        }
        function Remove-Item {
            param([string]$Path, [string]$LiteralPath, [switch]$Recurse, [switch]$Force)
            if ($PSBoundParameters.ContainsKey('LiteralPath')) {
                $removeItemCalls.Add($LiteralPath)
                return
            }
            $badCalls.Add("Remove-Item without -LiteralPath: $Path")
        }
        function Write-Host { param([Parameter(ValueFromRemainingArguments=$true)]$Rest) }
        Remove-FFmpegContextMenuKeys
    }

    Assert-True ($badCalls.Count -eq 0) "Runtime uninstall never invokes Test-Path/Remove-Item without -LiteralPath"
    Assert-True ($testPathCalls -contains 'HKCU:\Software\Classes\*\shell\FFmpegConvert') "Runtime Test-Path receives wildcard key via -LiteralPath"
    Assert-True ($removeItemCalls -contains 'HKCU:\Software\Classes\*\shell\FFmpegConvert') "Runtime Remove-Item receives wildcard key via -LiteralPath"
    Assert-True ($removedCount -eq 5) "Runtime uninstall removes all 5 registered keys ($removedCount)"
}

# 2. Launcher compiles cleanly and produces unique GUID batch filenames
$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("ffcm-utest-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null
try {
    $launcherCs = Join-Path $root 'launcher\FFmpegConvertLauncher.cs'
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
    $testExe = Join-Path $tmpRoot 'FFmpegConvertTest.exe'
    & $csc /nologo /target:winexe /optimize+ /r:Microsoft.CSharp.dll "/out:$testExe" $launcherCs
    Assert-True (($LASTEXITCODE -eq 0) -and (Test-Path -LiteralPath $testExe)) "FFmpegConvertLauncher.cs compiles cleanly"

    $asm = [System.Reflection.Assembly]::Load([System.IO.File]::ReadAllBytes($testExe))
    $launcherType = $asm.GetType('FFmpegConvertLauncher')
    $makeList = $launcherType.GetMethod('MakeListFilePath', [System.Reflection.BindingFlags]'Static,NonPublic,Public')
    Assert-True ($null -ne $makeList) "FFmpegConvertLauncher.MakeListFilePath exists"
    if ($makeList) {
        $p1 = $makeList.Invoke($null, [object[]]@([string]$tmpRoot))
        $p2 = $makeList.Invoke($null, [object[]]@([string]$tmpRoot))
        Assert-True ($p1 -ne $p2) "Two MakeListFilePath calls produce distinct filenames"
        Assert-True ([IO.Path]::GetFileName($p1) -match '^ffmpeg_convert_[0-9a-f]{32}\.txt$') "Batch filename uses 32-hex GUID pattern"
        Assert-True ([IO.Path]::GetFileName($p1) -ne 'ffmpeg_convert_batch.txt') "Does not use colliding fixed ffmpeg_convert_batch.txt"
    }

    # 3. install.ps1 copies ffmpeg-convert.ps1 next to FFmpegConvert.exe
    $installText = [System.IO.File]::ReadAllText((Join-Path $root 'install.ps1'))
    Assert-True ($installText -match 'Copy-Item\b[^\r\n]*\$scriptPath[^\r\n]*Split-Path[^\r\n]*\$launcherPath') "install.ps1 copies ffmpeg-convert.ps1 next to FFmpegConvert.exe"

    # 4. Version parity across ffmpeg-convert.ps1, FFmpegConvert.iss, FFmpegConvertLauncher.cs
    $psText  = [System.IO.File]::ReadAllText((Join-Path $root 'ffmpeg-convert.ps1'))
    $issText = [System.IO.File]::ReadAllText((Join-Path $root 'installer\FFmpegConvert.iss'))
    $csText  = [System.IO.File]::ReadAllText($launcherCs)
    $vPs  = ([regex]::Match($psText, '\$scriptVersion\s*=\s*"([^"]+)"')).Groups[1].Value
    $vIss = ([regex]::Match($issText, '#define AppVersion "([^"]+)"')).Groups[1].Value
    $vCs  = ([regex]::Match($csText, 'AssemblyVersion\("(\d+\.\d+\.\d+)\.0"\)')).Groups[1].Value
    Assert-True (($vPs -ne '') -and ($vPs -eq $vIss) -and ($vPs -eq $vCs)) "Version matches across ffmpeg-convert.ps1 ($vPs), FFmpegConvert.iss ($vIss), FFmpegConvertLauncher.cs ($vCs)"
} finally {
    if (Test-Path -LiteralPath $tmpRoot) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force
    }
}

Write-Host "Summary: $passed passed, $failed failed"
if ($failed -gt 0) { exit 1 }
exit 0
