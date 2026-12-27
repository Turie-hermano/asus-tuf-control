# collect-windows.ps1 - read-only inventory of the ASUS TUF FX507VV for MUX RE.
# Run elevated: powershell -ExecutionPolicy Bypass -File tools\collect-windows.ps1
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
$Data = Join-Path $Root 'data'
foreach ($d in 'system','nvidia','wmi','edid','registry','hardware') {
    New-Item -ItemType Directory -Force -Path (Join-Path $Data $d) | Out-Null
}

function Write-Utf8([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}
function Save-Json($Object, [string]$RelPath, [int]$Depth = 10) {
    $Path = Join-Path $Data $RelPath
    $json = $Object | ConvertTo-Json -Depth $Depth
    Write-Utf8 $Path $json
    Write-Host "wrote $RelPath ($([Math]::Round((Get-Item $Path).Length/1KB,1)) KB)"
}
function Convert-Value($v) {
    if ($null -eq $v) { return $null }
    if ($v -is [byte[]]) { return (($v | ForEach-Object { $_.ToString('x2') }) -join '') }
    if ($v -is [char[]]) { return (-join $v) }
    if ($v -is [System.Management.ManagementBaseObject]) { return ($v.PSObject.Properties | Where-Object { $_.Name -notmatch '^(PS|__|Cim|ClassPath|Qualifiers|Properties|SystemProperties|Site|Container)$' } | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join '; ' }
    if ($v -is [string] -or $v -is [ValueType]) { return $v }
    return [string]$v
}

# ---------------------------------------------------------------- system ---
$cs   = Get-CimInstance Win32_ComputerSystem
$bios = Get-CimInstance Win32_BIOS
$bb   = Get-CimInstance Win32_BaseBoard
$csp  = Get-CimInstance Win32_ComputerSystemProduct
$os   = Get-CimInstance Win32_OperatingSystem
$cpu  = Get-CimInstance Win32_Processor
$mem  = Get-CimInstance Win32_PhysicalMemory
$bat  = Get-CimInstance Win32_Battery
Save-Json ([ordered]@{
    collected_at = (Get-Date).ToString('o')
    computer = $cs; bios = $bios; baseboard = $bb; product = $csp
    os = $os; cpu = $cpu; memory = $mem; battery = $bat
}) 'system\machine.json'

# Raw SMBIOS table (provider 'RSMB' = 0x52534D42)
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class FwTable {
  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern uint GetSystemFirmwareTable(uint sig, uint id, IntPtr buf, uint size);
}
'@
    $sz = [FwTable]::GetSystemFirmwareTable(0x52534D42, 0, [IntPtr]::Zero, 0)
    $buf = [Runtime.InteropServices.Marshal]::AllocHGlobal([int]$sz)
    $r = [FwTable]::GetSystemFirmwareTable(0x52534D42, 0, $buf, $sz)
    $bytes = New-Object byte[] $r
    [Runtime.InteropServices.Marshal]::Copy($buf, $bytes, 0, [int]$r)
    [Runtime.InteropServices.Marshal]::FreeHGlobal($buf)
    [IO.File]::WriteAllBytes((Join-Path $Data 'system\smbios.bin'), $bytes)
    Write-Host "wrote system\smbios.bin ($($bytes.Length) bytes)"
} catch { Write-Host "SMBIOS dump failed: $($_.Exception.Message)" }

# All PnP devices, with all properties as key -> string map (compact but complete)
$pnpOut = foreach ($d in (Get-PnpDevice -PresentOnly | Sort-Object Class, InstanceId)) {
    $props = [ordered]@{}
    foreach ($pr in (Get-PnpDeviceProperty -InstanceId $d.InstanceId -ErrorAction SilentlyContinue | Sort-Object KeyName)) {
        $props[$pr.KeyName] = Convert-Value $pr.Data
    }
    [PSCustomObject]@{
        Class = $d.Class; FriendlyName = $d.FriendlyName; Status = $d.Status
        InstanceId = $d.InstanceId; Problem = $d.Problem; Properties = $props
    }
}
Save-Json $pnpOut 'system\pnp-all-present.json' 8

# Focused view: PCI / ACPI / Display / Monitor / Firmware with full properties
$focus = $pnpOut | Where-Object {
    $_.InstanceId -match '^(PCI|ACPI|DISPLAY|HID|INTELAUDIO|USB)\\'
} | ForEach-Object {
    [PSCustomObject]@{
        Class = $_.Class; FriendlyName = $_.FriendlyName; Status = $_.Status
        InstanceId = $_.InstanceId; Problem = $_.Problem
        Properties = $_.Properties
    }
}
Save-Json $focus 'hardware\pnp-acpi-pci.json' 8

# Displays and monitors
$vc = Get-CimInstance Win32_VideoController
$dm = Get-CimInstance Win32_DesktopMonitor
$dcc = Get-CimInstance Win32_DisplayControllerConfiguration
$monitors = Get-PnpDevice -Class Monitor -PresentOnly | ForEach-Object {
    [PSCustomObject]@{ FriendlyName = $_.FriendlyName; InstanceId = $_.InstanceId; Status = $_.Status }
}
$displayClass = Get-PnpDevice -Class Display -PresentOnly | ForEach-Object {
    [PSCustomObject]@{ FriendlyName = $_.FriendlyName; InstanceId = $_.InstanceId; Status = $_.Status }
}
Save-Json ([ordered]@{ video_controllers = $vc; desktop_monitors = $dm; display_controller_configuration = $dcc; monitor_devices = $monitors; display_devices = $displayClass }) 'system\display.json'

# Services / drivers related to ASUS, ATK, NVIDIA
$svcFilter = 'asus|atk|armoury|aura|nvidia|nvlddmkm|nvpcf|nvvad|nvhd|nvcontainer|nvdisplay|nvmipc|nvtcp|gpu|mux|intel.*graphics|igfx'
$services = Get-CimInstance Win32_Service | Where-Object { $_.Name -match $svcFilter -or $_.DisplayName -match $svcFilter -or $_.PathName -match $svcFilter } |
    Select-Object Name, DisplayName, State, StartMode, PathName, Description
Save-Json $services 'system\services.json'
$drivers = Get-CimInstance Win32_SystemDriver | Where-Object { $_.Name -match $svcFilter -or $_.DisplayName -match $svcFilter -or $_.PathName -match $svcFilter } |
    Select-Object Name, DisplayName, State, StartMode, PathName, Description
Save-Json $drivers 'system\drivers.json'
$allDrv = Get-CimInstance Win32_SystemDriver | Select-Object Name, DisplayName, State, StartMode, PathName
Save-Json $allDrv 'system\drivers-all.json'

# Installed apps (uninstall registry)
$appPaths = @(
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$apps = Get-ItemProperty $appPaths -ErrorAction SilentlyContinue | Where-Object {
    $_.DisplayName -match 'ASUS|Armoury|MyASUS|AURA|NVIDIA|Intel|GPU|GameFirst|TUF'
} | Select-Object DisplayName, DisplayVersion, Publisher, InstallDate, InstallLocation, UninstallString |
    Sort-Object DisplayName -Unique
Save-Json $apps 'system\installed-apps.json'

# ASUS / NVIDIA services from registry (Service key names)
$svcKeyNames = Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -match 'asus|atk|armoury|aura|nvidia|nvlddmkm|nvpcf|nvvad|nvhd|nvcontainer|nvdisplay|nvmipc|gpio|mux' } |
    Select-Object -ExpandProperty PSChildName
Write-Utf8 (Join-Path $Data 'system\relevant-service-keys.txt') ($svcKeyNames -join "`r`n")

# dxdiag (slow, ~10-30 s)
try {
    $dx = Join-Path $Data 'system\dxdiag.txt'
    Start-Process -FilePath "$env:WINDIR\System32\dxdiag.exe" -ArgumentList '/t', $dx -Wait -WindowStyle Hidden
    Write-Host "wrote system\dxdiag.txt"
} catch { Write-Host "dxdiag failed: $($_.Exception.Message)" }

# powercfg capabilities
try {
    $pc = (& powercfg /a 2>&1 | Out-String)
    Write-Utf8 (Join-Path $Data 'system\powercfg-a.txt') $pc
} catch {}

# acpidump via ACPICA tool if present
$acpidump = Join-Path $Root 'tools\iasl\acpidump.exe'
if (Test-Path $acpidump) {
    Push-Location (Join-Path $Data 'acpi')
    try {
        & $acpidump -b -o 'acpidump.bin' 2>&1 | Out-File -FilePath (Join-Path $Data 'acpi\acpidump.log') -Encoding utf8
    } catch {}
    Pop-Location
    $acpixtract = Join-Path $Root 'tools\iasl\acpixtract.exe'
    if ((Test-Path $acpixtract) -and (Test-Path (Join-Path $Data 'acpi\acpidump.bin'))) {
        New-Item -ItemType Directory -Force -Path (Join-Path $Data 'acpi\acpidump-tables') | Out-Null
        Push-Location (Join-Path $Data 'acpi\acpidump-tables')
        try { & $acpixtract -a ..\acpidump.bin 2>&1 | Out-File -FilePath (Join-Path $Data 'acpi\acpixtract.log') -Encoding utf8 } catch {}
        Pop-Location
    }
}

# ------------------------------------------------------------------ EDID ---
$edidRows = @()
$dispRoot = 'HKLM:\SYSTEM\CurrentControlSet\Enum\DISPLAY'
foreach ($m in (Get-ChildItem $dispRoot -ErrorAction SilentlyContinue)) {
    foreach ($inst in (Get-ChildItem $m.PSPath -ErrorAction SilentlyContinue)) {
        $dp = Join-Path $inst.PSPath 'Device Parameters'
        if (-not (Test-Path $dp)) { continue }
        $edid = (Get-ItemProperty $dp -ErrorAction SilentlyContinue).EDID
        if ($edid -is [byte[]]) {
            $fname = ("{0}_{1}.bin" -f $m.PSChildName, ($inst.PSChildName -replace '[^A-Za-z0-9_.-]','_'))
            $path = Join-Path $Data "edid\$fname"
            [IO.File]::WriteAllBytes($path, $edid)
            $desc = $inst.GetValue('DeviceDesc')
            $drv  = $inst.GetValue('Driver')
            $edidRows += [PSCustomObject]@{ Monitor = $m.PSChildName; Instance = $inst.PSChildName; File = $fname; Bytes = $edid.Length; DeviceDesc = $desc; Driver = $drv }
        }
    }
}
Save-Json $edidRows 'edid\index.json'

# ---------------------------------------------------------------- NVIDIA ---
$nsmi = "$env:WINDIR\System32\nvidia-smi.exe"
if (Test-Path $nsmi) {
    try { (& $nsmi -q 2>&1 | Out-String) | Set-Content -Path (Join-Path $Data 'nvidia\nvidia-smi-q.txt') -Encoding utf8 } catch {}
    try { (& $nsmi -q -d DISPLAY 2>&1 | Out-String) | Set-Content -Path (Join-Path $Data 'nvidia\nvidia-smi-q-display.txt') -Encoding utf8 } catch {}
    try { (& $nsmi -L 2>&1 | Out-String) | Set-Content -Path (Join-Path $Data 'nvidia\nvidia-smi-L.txt') -Encoding utf8 } catch {}
    try { (& $nsmi --query-gpu=index,name,uuid,pci.bus_id,pci.device_id,pci.sub_device_id,vbios_version,driver_version,display_mode,display_active,persistence_mode --format=csv 2>&1 | Out-String) | Set-Content -Path (Join-Path $Data 'nvidia\nvidia-smi-query.csv') -Encoding utf8 } catch {}
}

$regExports = @(
    @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'; File = 'nvidia\display-class.reg' },
    @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; File = 'nvidia\graphicsdrivers.reg' },
    @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Services\nvlddmkm'; File = 'nvidia\nvlddmkm.reg' },
    @{ Key = 'HKLM\SOFTWARE\NVIDIA Corporation'; File = 'nvidia\nvidia-software.reg' },
    @{ Key = 'HKLM\SOFTWARE\ASUS'; File = 'registry\asus-software.reg' },
    @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Enum\ACPI\ASUS2018'; File = 'registry\acpi-ASUS2018.reg' },
    @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Enum\ACPI\ASUS9001'; File = 'registry\acpi-ASUS9001.reg' },
    @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Enum\ACPI\NVDA0820'; File = 'registry\acpi-NVDA0820.reg' },
    @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Enum\ACPI\PNP0C14'; File = 'registry\acpi-PNP0C14.reg' }
)
foreach ($e in $regExports) {
    $out = Join-Path $Data $e.File
    & reg.exe export $e.Key $out /y *> $null
    if (Test-Path $out) { Write-Host "exported $($e.File) ($([Math]::Round((Get-Item $out).Length/1KB,1)) KB)" }
}

# Search display-driver registry keys for mux/optimus/dds related names
$hits = @()
$searchKeys = @(
    'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}',
    'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
)
foreach ($sk in $searchKeys) {
    foreach ($k in (Get-ChildItem $sk -Recurse -ErrorAction SilentlyContinue)) {
        $item = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
        if (-not $item) { continue }
        foreach ($p in $item.PSObject.Properties) {
            if ($p.Name -match 'mux|optimus|dds|dgpu|hybrid|dynamic|acpi|displaymode|display_mode') {
                $hits += [PSCustomObject]@{ Key = $k.Name; Name = $p.Name; Value = (Convert-Value $p.Value) }
            }
        }
    }
}
Save-Json $hits 'nvidia\registry-mux-related.json'

# --------------------------------------------------------------- WMI info ---
$wmiClassNames = Get-CimClass -Namespace root\WMI -ErrorAction SilentlyContinue | Select-Object -ExpandProperty CimClassName
Write-Utf8 (Join-Path $Data 'wmi\root-wmi-classes.txt') ($wmiClassNames -join "`n")

$asusClassNames = $wmiClassNames | Where-Object { $_ -match 'Asus|ATK|Armoury|Nv|Mux|Gpu|Display' }
$classDump = @()
foreach ($cn in $asusClassNames) {
    try {
        $cc = Get-CimClass -Namespace root\WMI -ClassName $cn -ErrorAction Stop
        $methods = foreach ($m in $cc.CimClassMethods) {
            [PSCustomObject]@{
                Name = $m.Name; ReturnType = $m.ReturnType.ToString()
                Parameters = @(foreach ($p in $m.Parameters.GetEnumerator()) {
                    [PSCustomObject]@{
                        Name = $p.Value.Name; CimType = $p.Value.CimType.ToString()
                        Qualifiers = @($p.Value.Qualifiers | ForEach-Object { "$($_.Name)=$($_.Value)" })
                    }
                })
            }
        }
        [PSCustomObject]@{
            Class = $cn
            Properties = @($cc.CimClassProperties | ForEach-Object { [PSCustomObject]@{ Name = $_.Name; CimType = $_.CimType.ToString() } })
            Methods = @($methods)
        }
    } catch { Write-Host "WMI class $cn failed: $($_.Exception.Message)" }
}
Save-Json $classDump 'wmi\asus-nv-classes.json' 12

# Read-only calls on AsusAtkWmi_WMNB instance (DSTS etc.)
$calls = [ordered]@{ collected_at = (Get-Date).ToString('o'); dsts = @(); misc = @(); events = @() }
$inst = Get-WmiObject -Namespace root\WMI -Class AsusAtkWmi_WMNB -ErrorAction SilentlyContinue
if ($inst) {
    # Candidate device ids: ASUS WMI device ids relevant to GPU/display plus common ones.
    $candidateIds = [ordered]@{
        'GPU_MUX (0x00090016)' = 0x00090016
        'GPU_MUX_VIVO (0x00090026)' = 0x00090026
        '0x00090020' = 0x00090020
        '0x00090019' = 0x00090019
        '0x00090014' = 0x00090014
        '0x0009001D' = 0x0009001D
        '0x001200C2' = 0x001200C2
        '0x00060024' = 0x00060024
        '0x00060025' = 0x00060025
        '0x00130024' = 0x00130024
        '0x00120057' = 0x00120057
        '0x00120092' = 0x00120092
    }
    foreach ($k in $candidateIds.Keys) {
        $id = [uint32]$candidateIds[$k]
        try {
            $r = $inst.DSTS($id)
            $calls.dsts += [PSCustomObject]@{ Label = $k; DeviceId = ('0x{0:X8}' -f $id); Raw = [uint32]$r.device_status; Hex = ('0x{0:X8}' -f [uint32]$r.device_status) }
        } catch {
            $calls.dsts += [PSCustomObject]@{ Label = $k; DeviceId = ('0x{0:X8}' -f $id); Error = $_.Exception.Message }
        }
    }
    foreach ($mn in 'SFUN','GLCD','BSTS','SPEC','KBNI') {
        try {
            $r = $inst.$mn()
            $props = @{}
            foreach ($p in $r.PSObject.Properties) { if ($p.Name -notmatch '^(PS|__|Cim|ClassPath|Qualifiers|Properties|SystemProperties|Site|Container)$') { $props[$p.Name] = Convert-Value $p.Value } }
            $calls.misc += [PSCustomObject]@{ Method = $mn; Result = $props }
        } catch { $calls.misc += [PSCustomObject]@{ Method = $mn; Error = $_.Exception.Message } }
    }
    foreach ($arg in @(@(0,0), @(1,0))) {
        try {
            $r = $inst.VERS([uint32]$arg[0], [uint32]$arg[1])
            $calls.misc += [PSCustomObject]@{ Method = 'VERS'; Args = $arg; Result = (Convert-Value $r.implemented_version_in_BIOS) }
        } catch { $calls.misc += [PSCustomObject]@{ Method = 'VERS'; Args = $arg; Error = $_.Exception.Message } }
    }
    foreach ($arg in 0..3) {
        try {
            $r = $inst.GDSP([uint32]$arg)
            $calls.misc += [PSCustomObject]@{ Method = 'GDSP'; Args = @($arg); Result = (Convert-Value $r.Status) }
        } catch { $calls.misc += [PSCustomObject]@{ Method = 'GDSP'; Args = @($arg); Error = $_.Exception.Message } }
    }
} else {
    $calls.error = 'AsusAtkWmi_WMNB instance not found'
}
Save-Json $calls 'wmi\asus-wmi-calls.json' 10

# Live AsusAtkWmiEvent instances (if any)
try {
    $ev = Get-CimInstance -Namespace root\WMI -ClassName AsusAtkWmiEvent -ErrorAction SilentlyContinue | Select-Object -First 20
    Save-Json $ev 'wmi\asus-wmi-events.json'
} catch {}

Write-Host 'DONE'
