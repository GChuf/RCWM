[console]::InputEncoding = [text.utf8encoding]::UTF8
[system.console]::OutputEncoding = [System.Text.Encoding]::UTF8

$host.UI.RawUI.WindowTitle = "RCWM: SCP from ..."

$path = $args[0]

# add trailing backslash for copying directly into drives
if ($path.Length -eq 3 -and $path[2] -eq '"') {
	$path = $path.substring(0,2)
	$dest = '"' + $path + '\"'
    $path += '\\'
} else {
	#powershell adds quotes to paths with spaces by itself - with our own quotes, scp gets them as part of the path in pwsh 7.3+
	$dest = '"' + $path + '"'
}



$user = Read-Host "Enter username"
$h0st = Read-Host "Enter source IP or hostname"
$src = Read-Host "Enter source file/folder"

$command = $user + "@" + $h0st + ":" + $src
Write-Host "Executing scp -r $command $dest"
# scp writes its own error message to the console; keep the window open so it can be read
try {
	scp -r $command $path
	$scpFailed = $LASTEXITCODE -ne 0
	$scpError = "scp failed (exit code $LASTEXITCODE), see the error above."
} catch {
	$scpFailed = $true
	$scpError = $_.Exception.Message
}

if ($scpFailed) {
	Write-Host $scpError -ForegroundColor red
	Read-Host "Press Enter to exit" | Out-Null
} else {
	start-sleep 1
}