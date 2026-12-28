## INFO

# Flags used when robocopying:
#/E      : Copy Subdirectories, including Empty ones
#/NP     : No Progress - don't display percentage copied
#/NJH    : No Job Header
#/NJS    : No Job Summary
#/NC     : No Class - don't log file classes
#/NS     : No Size - don't log file sizes
#/MT[:n] : Do multi-threaded copies with n threads (default 8)
#/R:1    : Retry once on failed copies (default is 1 million retries - hangs on locked files)
#/W:1    : Wait 1 second between retries (default 30)

# When moving, these flags are added. Robocopy only deletes what it has moved, everything else stays in the source:
#/MOV    : move files
#/MOVE   : move files and folders
#/XJD    : eXclude links to other folders (Junctions, symbolic links) - robocopy would take the files out of those folders

# When overwriting, flags remain the same. Destination files with the same names will be overwritten with source files.
# When moving, these flags are added to also overwrite files that look the same (same size and date) - robocopy would leave them in the source:
#/IS     : Include Same files.
#/IT     : Include Tweaked files (different attributes).
#/IM     : Include Modified files (different change time) - only in newer windows versions.

# When merging, these flags are added to not overwrite any files:
#/XC     : eXclude Changed files.
#/XN     : eXclude Newer files.
#/XO     : eXclude Older files.



#Set UTF-8 encoding
[console]::InputEncoding = [text.utf8encoding]::UTF8
[system.console]::OutputEncoding = [System.Text.Encoding]::UTF8

$Host.UI.RawUI.WindowTitle = "RCWM: robocopy"

#set high process priority
[System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = 'High'

$robocopy = "$env:SystemRoot\System32\robocopy.exe"

#pwsh 7.3+ doesn't drop empty arguments ($flag, $copyEmptyDirectoriesFlag) - robocopy takes "" as "all files",
#so copying or moving a single file would also take the other files in its folder
if ($psversiontable.PSVersion.Major -ge 7) { $PSNativeCommandArgumentPassing = "Legacy" }

#These replace Write-Host, Read-Host, Start-Sleep and Remove-ItemProperty.
#Avoid cmdlets from Microsoft.PowerShell.Utility and Microsoft.PowerShell.Management in this script (also echo, measure, Test-Path, New-Item, Add-Type):
#the first use of each module makes powershell load it, which takes longer than the rest of the script
function Write-Line { [Console]::WriteLine($args -join " ") }

function Write-ColorLine([string]$text, [string]$color) {
	[Console]::ForegroundColor = $color
	[Console]::WriteLine($text)
	[Console]::ResetColor()
}

function Read-Line([string]$text) {
	[Console]::Write($text + ": ")
	[Console]::ReadLine()
}

function Wait-Seconds([int]$seconds) { [System.Threading.Thread]::Sleep($seconds * 1000) }

function Clear-List {
	$listKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("SOFTWARE\RCWM\$command", $true)
	foreach ($name in $listKey.GetValueNames()) { $listKey.DeleteValue($name) }
	$listKey.Close()
}

function Test-Directory([string]$path) { [System.IO.Directory]::Exists($path) }
function Test-File([string]$path) {
	if ($path.Length -lt 260) { return [System.IO.File]::Exists($path) }

	#windows powershell doesn't find files with longer paths (unless they are enabled in windows), but it can list them
	try {
		return ([System.IO.Directory]::GetFiles($path.Substring(0, $path.LastIndexOf("\"))) -contains $path)
	} catch {
		return $true #can't tell - better to ask than to overwrite the file
	}
}

#folder of a file, without the trailing backslash - windows powershell quotes paths with spaces,
#and the backslash in "C:\my folder\" would escape the closing quote. Drives keep it (C:\)
function Get-ParentFolder([string]$path, [string]$name) {
	$folder = $path.Substring(0, $path.Length - $name.Length - 1)
	if ($folder.EndsWith(":")) { $folder += "\" }
	return $folder
}

#true if both paths lead to the same folder, even through a mapped drive or a link
function Test-SameDirectory([string]$path1, [string]$path2) {
	$path1 = $path1.TrimEnd("\")
	$path2 = $path2.TrimEnd("\")
	if ([string]::Equals($path1, $path2, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }

	#different paths - create a temporary file in the first folder and check if it shows up in the second one
	$file = "\rcwm-" + [System.Guid]::NewGuid() + ".tmp"
	try {
		$stream = [System.IO.File]::Create($path1 + $file, 1, [System.IO.FileOptions]::DeleteOnClose)
		$found = Test-File ($path2 + $file)
		$stream.Close()
		return $found
	} catch {
		return $false #no write access
	}
}

#true if the destination is $folder or a folder inside it, even through a mapped drive or a link
#$name has to exist in the destination - then it also has to show up inside $folder, so most folders can be ruled out quickly
function Test-DestinationInside([string]$folder, [string]$name) {
	$parts = ([string]$destDir).split("\")
	$subDir = ""
	for ($i = $parts.Length - 1; $i -ge 0; $i--) {
		if ((Test-Directory "$folder$subDir\$name") -and (Test-SameDirectory $destDir "$folder$subDir")) { return $true }
		$subDir = "\" + $parts[$i] + $subDir
	}
	return $false
}

function NoListAvailable {
	if ($mode -eq "m") {
		Write-Line "List of folders to be $string1 does not exist!"
		Wait-Seconds 1
		Write-Line "Create the list by right-clicking on folders and selecting $string2."
		Wait-Seconds 3
		exit
	} elseif ($mode -eq "s") {
		Write-Line "Folder to be $string1 does not exist!"
		Wait-Seconds 1
		Write-Line "Create one by right-clicking on a folder and selecting $string2."
		Wait-Seconds 3
		exit
	} elseif ($mode -eq "p") {
		Write-Line "Items to be $string1 do not exist!"
		Wait-Seconds 1
		Write-Line "Try selecting and pressing Ctrl+C again."
		Wait-Seconds 3
		exit
	}
}

#robocopy reads names that start with "-" as options: a file called "-mir" would delete everything else in the destination
#use "?mir" for such files, and exclude the other files that it also stands for (e.g. "amir")
function Get-FileFilter([string]$folder, [string]$name) {
	if (-not $name.StartsWith("-")) { return $name }

	$filter = "?" + $name.Substring(1)
	$filter
	foreach ($file in [System.IO.Directory]::GetFiles($folder, $filter)) {
		$otherName = $file.Substring($file.LastIndexOf("\") + 1)
		if ($otherName -ne $name) { "/XF"; $otherName }
	}
}

#flag for folders and files: /MOV would leave empty folders in the source, /MOVE could delete the folder that a single file was in
function Get-Flag {
	if ($command -eq "rcmov" -and $isDirectory) { return "/MOVE", "/XJD" }
	return $flag
}

#true if the folder that should be moved is a link (junction, symbolic link). /XJD only works for links inside of it
function Test-MovedLink {
	if ($command -ne "rcmov" -or -not $isDirectory) { return $false }
	if (-not ([System.IO.File]::GetAttributes($fullPath) -band [System.IO.FileAttributes]::ReparsePoint)) { return $false }

	#OneDrive folders have the same attribute, but their own tags (0x9000...)
	if (@(& "$env:SystemRoot\System32\fsutil.exe" reparsepoint query $fullPath)[0] -match "0x9000") { return $false }

	Write-ColorLine "Can't move $fullPath - it's a link to another folder" red
	return $true
}

#true if something was not copied or moved
function Test-Failed {
	#after a move the source has to be gone. The exit code doesn't tell if files were skipped, or if robocopy was closed
	if ($command -eq "rcmov" -and ((Test-Directory $fullPath) -or (Test-File $fullPath))) {
		Write-ColorLine "Not everything was moved, this still exists: $fullPath" red
		if ($isDirectory) { Write-ColorLine "Links to other folders are not moved, only files and normal folders" red }
		return $true
	}
	return ($LASTEXITCODE -ge 8) #anything less than 8 is OK from robocopy
}

#true if the source is somewhere inside $folder, even through a mapped drive or a link
function Test-SourceInside([string]$folder) {
	if (($fullPath + "\").StartsWith($folder + "\", [System.StringComparison]::OrdinalIgnoreCase)) { return $true }

	#different paths - create a temporary file in the source and look for it in the folder (/L only lists files)
	$file = "rcwm-" + [System.Guid]::NewGuid() + ".tmp"
	$time = [System.IO.Directory]::GetLastWriteTimeUtc($fullPath)
	try { $stream = [System.IO.File]::Create("$fullPath\$file", 1, [System.IO.FileOptions]::DeleteOnClose) } catch { return $false } #no write access

	& $robocopy $folder "$env:TEMP\$file" $file /L /S /XJD /R:0 /MT:32 > $null
	$exitCode = $LASTEXITCODE
	$stream.Close()
	try { [System.IO.Directory]::SetLastWriteTimeUtc($fullPath, $time) } catch {}

	#1: found, 8: some folders can't be read - then /MIR can't delete anything in them either
	if (-not (0, 1, 8, 9 -contains $exitCode)) { Stop-Mirror "could not check if the source is inside the destination" }
	return [bool]($exitCode -band 1)
}

#links (junctions, symbolic links) to other folders inside the destination of a mirror, without the path of the destination
function Get-Links([string]$subDir) {
	#powershell 4 and less can't list folders with longer paths
	if ("$longDestination$subDir".Length -ge 248 -and -not $longDestination.StartsWith("\\?\")) { return }

	foreach ($directory in ([System.IO.DirectoryInfo]"$longDestination$subDir").GetDirectories()) {
		$path = "$subDir\$($directory.Name)"
		#OneDrive folders have the same attribute as links
		if (($directory.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -and -not (Test-NormalFolder $path)) {
			$path
		} else {
			Get-Links $path
		}
	}
}

#robocopy knows which folders are not links - with /XJD it lists only those. The log file keeps special characters in the names
function Test-NormalFolder([string]$path) {
	if (-not $script:normalFolders) {
		$script:normalFolders = @{}
		$log = [System.IO.Path]::GetTempFileName()
		& $robocopy $destination "$log.none" /L /E /XJD /NFL /NJH /NJS /NC /NS /NP /R:0 "/UNILOG:$log" > $null
		foreach ($line in [System.IO.File]::ReadAllLines($log, [System.Text.Encoding]::Unicode)) { $normalFolders[$line.Trim("`t")] = $true }
		[System.IO.File]::Delete($log)
	}
	return $normalFolders.ContainsKey("$destination$path\")
}

function Stop-Mirror([string]$text) {
	Write-ColorLine "Can't mirror: $text" red
	[void](Read-Line "Press Enter to exit")
	exit
}

$command = $args[0] #copy / move / mirror
$mode = $args[1] #single, multiple, paste (from clipboard)

if ($command -eq "rcmov") {
	$flag = "/MOV"
	$string1 = "moved"
	$string2 = "'Move file/directory'"
	$string3 = "moving"
    $string4 = "move"
} elseif ($command -eq "rcopy") {
	$flag=""
	$string1 = "copied"
	$string2 = "'Copy file/directory'"
	$string3 = "copying"
    $string4 = "copy"
} elseif  ($command -eq "miror") {
	$flag="/MIR"
	$string1 = "mirrored"
	$string2 = "'Mirror Source'"
	$string3 = "mirroring"
    $string4 = "mirror"
}

#get directory into which we paste - only for powershell v2 and still relevant in rcwm v3
if ($args[2] -eq $null) #pwsh 4 and less, uses rcp.cmd: reg add HKCU\SOFTWARE\RCWM /v dir /t REG_MULTI_SZ /f /d %1 1>NUL
{
	#$regInsert = (Get-ItemProperty -Path 'HKCU:\SOFTWARE\RCWM').dir #must not be string, but string array
	$regInsertKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("SOFTWARE\RCWM")
	$regInsert = $regInsertKey.GetValue("dir")
	$regInsertKey.Close()
	$destDir = $regInsert

	#fix inserts like "\0" into registry, which translates into new line ... (every folder that starts with "0" has this problem)
	#if folder name begins with "0", registry doesn't work ..... (\0) == "newline"

	if ($regInsert.Count -ge 2) { #if more than 1 line

		foreach ($part in $regInsert) {
			[string]$tempString += [string]$part + "\0"
		}

		#subtract last 2 symbols
		[string]$destDir = [string]$tempString.substring(0,$tempString.length-2)

	}
	elseif ($regInsert[0][2] -eq '"') { #copying directly into a drive
		$destDir = $reginsert[0].substring(0,2)
	}

} else {

	#fix issues with trailing backslash when copying directly into drives
	If (($args[2][-1] -eq "'" ) -and ($args[2][-2] -eq "\" )){ #pwsh v5
		$destDir = $args[2].substring(1,2)
	} elseif (($args[2][-1] -eq '"' ) -and ($args[2][-2] -eq ':' )){ #pwsh v7
		$destDir = $args[2].substring(0,2)
	} else {
		$destDir = $args[2]
	}

}

$destDirectoryDisplay = "'" + $destDir + "'"

#destination for files: when copying directly into a drive, "C:" alone would mean the current directory on that drive (usually system32)
$destDirFiles = [string]$destDir
if ($destDirFiles.EndsWith(":")) { $destDirFiles += "\" }

$pwshV2 = ($psversiontable.PSVersion.Major -eq 2)

if ($mode -eq "p") {

	#get list form clipboard
	#check if folders and files exist
	[void][System.Reflection.Assembly]::LoadWithPartialName("System.Windows.Forms")

	$sourcesArray = [System.Windows.Forms.Clipboard]::GetFileDropList()
	$sourcesArrayLength = @($sourcesArray | Where-Object {$_ -ne $null}).Length
	if ($sourcesArrayLength -eq 0) {
		NoListAvailable
	}

} else {

	#get array of contents of paths inside HKCU\SOFTWARE\RCWM\command

	#$sourcesArray = (Get-Item -Path Registry::HKCU\SOFTWARE\RCWM\$command).property 2> $null
	$sourcesArrayKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("SOFTWARE\RCWM\$command")
    $sourcesArray = $sourcesArrayKey.GetValueNames()
    $sourcesArrayKey.Close()

	$sourcesArrayLength = @($sourcesArray | Where-Object {$_ -ne $null}).Length

	#delete '(default)' in first place
	try {
		if ( $sourcesArray[0] -eq "(default)" ) {
			if ($sourcesArrayLength -eq 1) {
				$sourcesArray = $null
			} else {
				$sourcesArray = $sourcesArray[1..($sourcesArray.Length-1)]
			}
		} elseif ( $sourcesArray -eq "(default)" ) { #empty registry and powershell v2
			NoListAvailable
		}
	} catch {
		NoListAvailable
	}

	#check if list of folders to be copied exist
	if ( $sourcesArrayLength -eq 0 ) {
		NoListAvailable
	}
	
}

#skip prompt on single mode
if ($mode -ne "s") {

	if ( $sourcesArrayLength -eq 1 ) {
		Write-Line "You're about to $string4 the following file/folder into" $destDirectoryDisplay":"
	} else {
		Write-Line "You're about to $string4 the following" $sourcesArrayLength "files/folders into" $destDirectoryDisplay":"
	}

	$sourcesArray

	#Prompt
	Do {
		$Valid = $True
		[string]$prompt = Read-Line "Is this okay? (Y/N)"
		Switch ($prompt) {

			default {
				Write-Line "Not a valid entry."
				$Valid = $False
			}	

			{"y", "yes" -contains $_} {
				$copy = $True
			}
			
			{"n", "no" -contains $_} {

				Do {
					[string]$prompt = Read-Line "Delete list of folders? (Y/N)"
					Switch ($prompt) {
					
						default {
							Write-Line "Not a valid entry."
							$Valid = $False
						}	

						{"y", "yes" -contains $_} {
							if ($mode -eq "p") {
								[System.Windows.Forms.Clipboard]::Clear()
							} else {
								Clear-List
							}
							Write-Line "List deleted."
							Wait-Seconds 2
							exit
						}

						{"n", "no" -contains $_} {
							Write-Line "Aborting."
							Wait-Seconds 3
							exit
						}

					}
				} Until ($Valid)
			}
		}
	} Until ($Valid)

} else { #on single mode just set $copy to $True
	$copy = $True
}

If ( $copy -eq $True ) {

	Write-Line "Begin $string3 ..."
	Write-Line ""

	$missingCount = 0
	$failedCount = 0
	foreach ($fullPath in $sourcesArray) {

		if (Test-Directory $fullPath) { #if source is a folder
			$isDirectory = $true

			$filename = ""
			$copyEmptyDirectoriesFlag = "/E"

			if ($pwshV2) {
				$sourceDir = ($fullPath -split "\\")[-1]
			} else {
				$sourceDir = $fullPath.split("\")[-1]
			}

			$sourceDirFullPath = $fullPath
			#dest: target dir + folder
			[string]$destination = [string]$destDir + "\" + [string]$sourceDir

			#destination check for merge
			[string]$destinationToCheck = [string]$destination
			#echo "checking destination: folder:"
			#echo $destinationToCheck

		} elseif (Test-File $fullPath) { #if source is a file
			$isDirectory = $false

			$copyEmptyDirectoriesFlag = ""

			if ($pwshV2) {
				$sourceDir = ($fullPath -split "\\")[-2]
				$filename = ($fullPath -split "\\")[-1]
			} else {
				$sourceDir = $fullPath.split("\")[-2]
				$filename = $fullPath.split("\")[-1]
			}

			#trim filename from the path - filename is passed as another argument into robocopy
			#and is empty in case source is a folder
			#$sourceDirFullPath = ($fullPath -replace "\\$filename$", "") - does not work for special chars inside filename

			$sourceDirFullPath = Get-ParentFolder $fullPath $filename

			#dest: target dir
			[string]$destination = $destDirFiles

			#destination check for merge
			[string]$destinationToCheck = [string]$destDir + "\" + [string]$filename

		} else {
			Write-Line "Source file or folder" $fullPath "does not exist!"
			$missingCount++
			Wait-Seconds 1
			continue
		}

		if ($isDirectory -and ([string]$destDir + "\").StartsWith($fullPath + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
			Write-ColorLine "Can't $string4 a folder into itself: $fullPath" red
			$failedCount++
			continue
		}

		#if folder (or file) exists in the destination
		if ((Test-Directory $destinationToCheck) -or (Test-File $destinationToCheck)) {
			if ($command -eq "rcmov" -and (Test-SameDirectory $destination $sourceDirFullPath)) {
				#it's already there - overwriting a folder with itself would delete it
				Write-ColorLine "$fullPath is already in $destDirectoryDisplay" red
				$failedCount++
				continue
			}
			if ($isDirectory -and (Test-DestinationInside $fullPath $sourceDir)) {
				Write-ColorLine "Can't $string4 a folder into itself: $fullPath" red
				$failedCount++
				continue
			}
			if ($command -eq "miror" -and (Test-SourceInside $destination)) {
				#the source doesn't contain itself, so /MIR would delete it
				Write-ColorLine "Can't mirror $fullPath - it's inside the destination and would be deleted" red
				$failedCount++
				continue
			}
			if (Test-MovedLink) {
				$failedCount++
				continue
			}
			#store folders for merge prompt
			#overwrite - or just copy
			[string[]]$merge += $fullPath
		} elseif ($command -ne "miror") {
			#moving within the same volume - rename instead of copying all data and deleting the source
			if ($command -eq "rcmov" -and ([System.IO.Path]::GetPathRoot($fullPath) -eq [System.IO.Path]::GetPathRoot($destinationToCheck))) {
				try {
					if ($isDirectory) {
						[System.IO.Directory]::Move($fullPath, $destinationToCheck)
					} else {
						[System.IO.File]::Move($fullPath, $destinationToCheck)
					}
					Write-Line "Finished $string3 $fullPath"
					continue
				} catch {
					#e.g. a different volume mounted into a folder, or files in use - fall back to robocopy
					Write-Line "Could not move by renaming ($($_.Exception.Message.Trim())), using robocopy ..."
				}
			}
			if (Test-MovedLink) {
				$failedCount++
				continue
			}

			#if the source! is a folder, make new directory with the same name as the folder being copied
			if ($isDirectory) {
				try {
					[void][System.IO.Directory]::CreateDirectory($destination)
				} catch {
					Write-Line "Error! $($_.Exception.Message.Trim())"
					Wait-Seconds 3
					exit
				}
				if (Test-DestinationInside $fullPath $sourceDir) {
					[System.IO.Directory]::Delete($destination) #the empty folder from above
					Write-ColorLine "Can't $string4 a folder into itself: $fullPath" red
					$failedCount++
					continue
				}
			}
			$fileFilter = Get-FileFilter $sourceDirFullPath $filename
			Write-Line "Executing $robocopy `"$sourceDirFullPath`" `"$destination`" `"$fileFilter`" $(Get-Flag) $copyEmptyDirectoriesFlag /NP /NJH /NJS /NC /NS /R:1 /W:1 /MT:32"
			& $robocopy "$sourceDirFullPath" "$destination" $fileFilter $(Get-Flag) $copyEmptyDirectoriesFlag /NP /NJH /NJS /NC /NS /R:1 /W:1 /MT:32
			if (Test-Failed) { $failedCount++ }

			Write-Line "Finished $string3 $sourceDirFullPath\$filename"
		}
	}

	#if merge array exists
	if ($merge) {

		if ($command -eq "miror") {
			#/MIR would also delete files in other folders, if there are links to them in the destination
			#windows powershell needs the prefix for paths longer than 260 characters, powershell 4 and less don't support it
			Write-Line "Checking '$destination' ..."
			$longDestination = ("\\?\" + $destination).Replace("\\?\\\", "\\?\UNC\")
			try { [void]([System.IO.DirectoryInfo]$longDestination).GetDirectories() } catch { $longDestination = $destination }
			try { $links = @(Get-Links) } catch { Stop-Mirror "could not check the destination for links ($($_.Exception.Message.Trim()))" }

			#mirror runs in single mode (no prompt above), but /MIR deletes files - always confirm
			Write-Host "You're about to mirror '$sourceDirFullPath' into '$destination'."
			Write-Host "Files and folders in the destination that don't exist in the source will be DELETED." -ForegroundColor red
			if ($links) {
				Write-Host "These links in the destination will be DELETED too, but not the files in the folders they point to:" -ForegroundColor red
				foreach ($link in $links) { Write-Host "$destination$link" }
			}
			Do {
				$Valid = $True
				[string]$prompt = Read-Host -Prompt "Is this okay? (Y/N)"
				Switch ($prompt) {
					{"y", "yes" -contains $_} {}
					{"n", "no" -contains $_} {
						Write-Host "Aborting."
						Start-Sleep 2
						exit
					}
					default {
						Write-Host "Not a valid entry."
						$Valid = $False
					}
				}
			} Until ($Valid)

			try {
				foreach ($link in $links) { [System.IO.Directory]::Delete("$longDestination$link") }
			} catch {
				Stop-Mirror "could not remove the link '$destination$link' ($($_.Exception.Message.Trim()))"
			}

			Write-Line "Executing $robocopy `"$sourceDirFullPath`" `"$destination`" $flag $copyEmptyDirectoriesFlag /NP /NJH /NJS /NC /NS /R:1 /W:1 /MT:32"
			& $robocopy "$sourceDirFullPath" "$destination" $flag /E /NP /NJH /NJS /NC /NS /R:1 /W:1 /MT:32
			if ($LASTEXITCODE -ge 8) { $failedCount++ }

			Write-Line "Finished $string3 $sourceDirFullPath"
		} else {

			Write-Line "Successfully copied" $($sourcesArrayLength - $merge.length - $missingCount - $failedCount) "out of" $sourcesArrayLength "items."

			if ($merge.length -eq 1) {
				Write-Line "The following folder or file already exists inside" $destDirectoryDisplay":"
			} else {
				Write-Line "The following" $merge.length "folders or files already exist inside" $destDirectoryDisplay":"
			}
			$merge

			$overwriteFlags = $null
			if ($command -eq "rcmov") {
				$overwriteFlags = "/IS", "/IT"
				if ((& $robocopy "/?") -match "/IM ") { $overwriteFlags += "/IM" }
			}

			Do {
				$Valid = $True
				Write-Line "Would you like to [O]verwrite files, [M]erge, or [A]bort?"
				Write-Line "Overwrite flags: /E $overwriteFlags"
				Write-Line "Merge flags:     /E /XC /XN /XO"
				[string]$prompt = Read-Line "(O/M/A)"
				Switch ($prompt) {
					{"o", "overwrite" -contains $_} {
						Write-Line "Overwriting ..."

						foreach ($fullPath in $merge) {

							if (Test-Directory $fullPath) { #if source is a folder
								$isDirectory = $true

								$copyEmptyDirectoriesFlag = "/E"

								if ($pwshV2) {
									$sourceDir = ($fullPath -split "\\")[-1]
								} else {
									$sourceDir = $fullPath.split("\")[-1]
								}

								$filename = ""

								$sourceDirFullPath = $fullPath
								#dest: target dir + folder
								[string]$destination = [string]$destDir + "\" + [string]$sourceDir

								#destination check for merge
								[string]$destinationToCheck = [string]$destination
								#echo "checking destination: folder:"
								#echo $destinationToCheck

							} elseif (Test-File $fullPath) { #if source is a file
								$isDirectory = $false

								$copyEmptyDirectoriesFlag = ""

								if ($pwshV2) {
									$sourceDir = ($fullPath -split "\\")[-2]
									$filename = ($fullPath -split "\\")[-1]
								} else {
									$sourceDir = $fullPath.split("\")[-2]
									$filename = $fullPath.split("\")[-1]
								}

								#trim filename from the path - filename is passed as another argument into robocopy
								#and is empty in case source is a folder
								$sourceDirFullPath = Get-ParentFolder $fullPath $filename


								#dest: target dir
								[string]$destination = $destDirFiles

								#destination check for merge
								[string]$destinationToCheck = [string]$destDir + "\" + [string]$filename
							} else {
								Write-Line "Source file or folder" $fullPath "does not exist!"
								Wait-Seconds 1
								continue
							}

							$fileFilter = Get-FileFilter $sourceDirFullPath $filename
							Write-Line "Executing $robocopy `"$sourceDirFullPath`" `"$destination`" `"$fileFilter`" $(Get-Flag) $copyEmptyDirectoriesFlag $overwriteFlags /NP /NJH /NJS /NC /NS /R:1 /W:1 /MT:32"
							& $robocopy "$sourceDirFullPath" "$destination" $fileFilter $(Get-Flag) $copyEmptyDirectoriesFlag $overwriteFlags /NP /NJH /NJS /NC /NS /R:1 /W:1 /MT:32
							if (Test-Failed) { $failedCount++ }

							Write-Line "Finished $string3 $sourceDirFullPath\$filename"

						}
					}
					{"m", "merge" -contains $_} {
						Write-Line "Merging ..."

						foreach ($fullPath in $merge) {

							if (Test-Directory $fullPath) { #if source is a folder
								$isDirectory = $true

								$copyEmptyDirectoriesFlag = "/E"

								if ($pwshV2) {
									$sourceDir = ($fullPath -split "\\")[-1]
								} else {
									$sourceDir = $fullPath.split("\")[-1]
								}

								$filename = ""

								$sourceDirFullPath = $fullPath
								#dest: target dir + folder
								[string]$destination = [string]$destDir + "\" + [string]$sourceDir

								#destination check for merge
								[string]$destinationToCheck = [string]$destination
								#echo "checking destination: folder:"
								#echo $destinationToCheck

							} elseif (Test-File $fullPath) { #if source is a file
								$isDirectory = $false

								$copyEmptyDirectoriesFlag = ""

								if ($pwshV2) {
									$sourceDir = ($fullPath -split "\\")[-2]
									$filename = ($fullPath -split "\\")[-1]
								} else {
									$sourceDir = $fullPath.split("\")[-2]
									$filename = $fullPath.split("\")[-1]
								}

								#trim filename from the path - filename is passed as another argument into robocopy
								#and is empty in case source is a folder
								$sourceDirFullPath = Get-ParentFolder $fullPath $filename
								#dest: target dir
								[string]$destination = $destDirFiles

								#destination check for merge
								[string]$destinationToCheck = [string]$destDir + "\" + [string]$filename
							} else {
								Write-Line "Source file or folder" $fullPath "does not exist!"
								Wait-Seconds 1
								continue
							}

							$fileFilter = Get-FileFilter $sourceDirFullPath $filename
							Write-Line "Executing $robocopy `"$sourceDirFullPath`" `"$destination`" `"$fileFilter`" $(Get-Flag) $copyEmptyDirectoriesFlag /NP /NJH /NJS /NC /NS /XC /XN /XO /R:1 /W:1 /MT:32"
							& $robocopy "$sourceDirFullPath" "$destination" $fileFilter $(Get-Flag) $copyEmptyDirectoriesFlag /NP /NJH /NJS /NC /NS /XC /XN /XO /R:1 /W:1 /MT:32
							if ($LASTEXITCODE -ge 8) { $failedCount++ }

							if ($command -eq "rcmov" -and $isDirectory) {
								#robocopy already removed everything it moved, files that are left were skipped (already exist in destination) or failed
								if ($LASTEXITCODE -ge 8) {
									Write-ColorLine "Robocopy failed for some files (exit code $LASTEXITCODE)" red
								}
								if (Test-Directory $sourceDirFullPath) {
									Write-ColorLine "Files and links that were not moved are still in $sourceDirFullPath" yellow
								}
							}

							Write-Line "Finished $string3 $sourceDirFullPath\$filename"

						}
					}
					{"A", "abort" -contains $_} {
						Write-Line "Aborted $string3 the remaining folders."

						Do {
							[string]$prompt = Read-Line "Delete list of remaining folders? (Y/N)"
							Switch ($prompt) {

								default {
									Write-Line "Not a valid entry."
									$Valid = $False
								}

								{"y", "yes" -contains $_} {

									if ($mode -eq "p") {
										[System.Windows.Forms.Clipboard]::Clear()
									} else {
										Clear-List
									}
									Write-Line "List deleted."
									Wait-Seconds 2
									exit
								}

								{"n", "no" -contains $_} {
									Write-Line "Aborting."
									Wait-Seconds 3
									exit
								}
							}
						} Until ($Valid)
					}
					default {
						Write-Line "Not a valid entry."
						$Valid = $False
					}
				}
			} Until ($Valid)
		}
	} elseif ($command -eq "miror" -and $failedCount -eq 0) {
		Write-ColorLine "Destination directory with the same name does not exist under $destDir" red
		Wait-Seconds 3
		exit
	}

	if ($mode -eq "p") {
		[System.Windows.Forms.Clipboard]::Clear()
	} else {
		Clear-List
	}
	Write-Line ""
	if ($failedCount -gt 0) {
		#keep the window open, so the errors from robocopy can be read
		Write-ColorLine "Not everything was $string1 - see the errors above." red
		[void](Read-Line "Press Enter to exit")
	} else {
		Write-ColorLine "Finished!" blue
		Wait-Seconds 1
	}
}
