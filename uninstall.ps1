# uninstall.ps1 — Remove all FFmpeg context menu entries
# Run: powershell -ExecutionPolicy Bypass -File uninstall.ps1

Write-Host "Removing FFmpeg Context Menu entries..." -ForegroundColor Cyan

function Remove-FFmpegContextMenuKeys {
    param(
        [string[]]$Keys = @(
            "HKCU:\Software\Classes\*\shell\FFmpegConvert",
            "HKCU:\Software\Classes\Directory\shell\FFmpegConvert",
            "HKCU:\Software\Classes\Directory\Background\shell\FFmpegConvert",
            "HKCU:\Software\Classes\Directory\shell\FFmpegBatchConvert",
            "HKCU:\Software\Classes\Directory\Background\shell\FFmpegBatchConvert"
        )
    )
    $removed = 0
    foreach ($key in $Keys) {
        # -LiteralPath is mandatory: HKCU:\Software\Classes\*\shell\... contains a
        # literal '*'. Without -LiteralPath, PowerShell treats '*' as a glob.
        if (Test-Path -LiteralPath $key) {
            Remove-Item -LiteralPath $key -Recurse -Force
            Write-Host "  Removed: $key" -ForegroundColor Gray
            $removed++
        } else {
            Write-Host "  Not found (skip): $key" -ForegroundColor DarkGray
        }
    }
    return $removed
}

Remove-FFmpegContextMenuKeys | Out-Null

Write-Host ""
Write-Host "Uninstall complete!" -ForegroundColor Green
Write-Host "Restart Explorer or log out/in if menu entries still appear." -ForegroundColor Yellow
Write-Host ""
Read-Host "Press Enter to close"
