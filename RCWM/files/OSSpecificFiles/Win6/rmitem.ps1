[console]::InputEncoding = [text.utf8encoding]::UTF8
[system.console]::OutputEncoding = [System.Text.Encoding]::UTF8

$host.UI.RawUI.WindowTitle = "RCWM: Remove"

$path = $args[0]
Remove-Item -LiteralPath $path -Recurse -ErrorVariable removeErrors -ErrorAction SilentlyContinue
$removed = $?

#powershell 4 and less can't remove paths longer than 260 characters, but rd can if the path starts with \\?\
#rd also removes links without touching the files in the folders they point to
if (@($removeErrors | Where-Object { $_.Exception -is [System.IO.PathTooLongException] }).Length -gt 0 -and [System.IO.Directory]::Exists($path)) {
    Write-Output "Some paths are longer than 260 characters, using rd ..."
    #cmd reads the path from a variable (/v:on), so that special characters (& % ^ !) in the name are safe
    $env:rcwmPath = ("\\?\" + $path).Replace("\\?\\\", "\\?\UNC\")
    cmd.exe /d /v:on /c 'rd /s /q "!rcwmPath!"'
    #the exit code of rd doesn't tell if something was left
    $removed = -not [System.IO.Directory]::Exists($path)
    if (-not $removed) { Write-Host "Not everything was removed, this still exists: $path" -ForegroundColor red }
} else {
    $removeErrors | Out-Default
}

if (-not $removed) {
    Start-Sleep -Seconds 3
} else {
    Write-Output "Finished!"
    Start-Sleep -Seconds 1
}