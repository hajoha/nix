# Runs once at the first logon (FirstLogonCommands in autounattend.xml).
# Only VM plumbing and footprint/speed tweaks; applications are installed by
# hand like on the real PCs. Log: C:\Windows\Temp\firstlogon.log
$ErrorActionPreference = 'Continue'
Start-Transcript -Path C:\Windows\Temp\firstlogon.log -Append
$setup = Split-Path -Parent $PSCommandPath

Write-Host '== virtio drivers, QEMU guest agent, SPICE agent (clipboard, auto-resize)'
Start-Process -Wait -FilePath "$setup\virtio-win-guest-tools.exe" -ArgumentList '/install', '/quiet', '/norestart'

Write-Host '== removing preinstalled apps'
$remove = Get-Content "$setup\debloat.txt" | Where-Object { $_ }
Get-AppxProvisionedPackage -Online | Where-Object { $remove -contains $_.DisplayName } | ForEach-Object {
    Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue | Out-Null
}
Get-AppxPackage -AllUsers | Where-Object { $remove -contains $_.Name } | ForEach-Object {
    Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue
}

Write-Host '== performance'
powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c  # High performance
foreach ($svc in 'SysMain', 'WSearch', 'DiagTrack') {
    Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
    Set-Service -Name $svc -StartupType Disabled -ErrorAction SilentlyContinue
}

Write-Host '== disk footprint'
powercfg /hibernate off                                   # no hiberfil.sys
DISM /Online /Set-ReservedStorageState /State:Disabled    # ~7 GB reserved for updates
compact.exe /CompactOS:always
DISM /Online /Cleanup-Image /StartComponentCleanup /ResetBase
# hand the freed blocks back to the qcow2 (discard=unmap on the host side)
Optimize-Volume -DriveLetter C -ReTrim

Stop-Transcript
Restart-Computer -Force
