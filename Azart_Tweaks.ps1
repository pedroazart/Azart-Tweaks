#requires -Version 5.1
<#
    Azart Tweaks v1.1 (PowerShell)
    Otimizador de desempenho para jogos - Windows 10/11

    - Backup POR VALOR do registro (desfaz exatamente o que foi alterado,
      inclusive removendo valores que nao existiam antes)
    - Backup de servicos (incluindo "Automatico - atraso") e tarefas agendadas
    - Salva o plano de energia original e o restaura ao desfazer
    - Modo simulacao (dry-run), log em arquivo e contagem de erros reais
    - Selecao item a item do que sera aplicado
    - Desfazer por item (ou tudo) e medicao antes/depois (RAM, processos, servicos)
    - NOVO v1.1: perfil automatico (le o hardware e escolhe as otimizacoes que combinam
      com aquele PC) e mais ajustes de registro para jogos

    Dados em: %ProgramData%\AzartTweaks  (state.json, azart.log)
    Execute pelo "Iniciar_Azart.bat" (ele cuida da politica de execucao)
    ou direto pelo PowerShell, sem baixar o .zip:
      irm https://raw.githubusercontent.com/pedroazart/Azart-Tweaks/main/Azart_Tweaks.ps1 | iex
#>
# Sem bloco param, para funcionar tambem quando rodado por "irm | iex".
# O usuario original vem por argumento (-OriginalUser) ou pela variavel AZART_ORIGINAL_USER.
$OriginalUser = $env:USERNAME
if ($env:AZART_ORIGINAL_USER) { $OriginalUser = $env:AZART_ORIGINAL_USER }
for ($i = 0; $i -lt (@($args).Count - 1); $i++) {
    if ($args[$i] -eq '-OriginalUser') { $OriginalUser = [string]$args[$i + 1] }
}
$OnlineUrl = 'https://raw.githubusercontent.com/pedroazart/Azart-Tweaks/main/Azart_Tweaks.ps1'

$ErrorActionPreference = 'Continue'
$script:Version = '1.1'

# ============================================================
#  Administrador
# ============================================================
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin  = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'Solicitando permissão de administrador...' -ForegroundColor Cyan
    try {
        if ($PSCommandPath) {
            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath), '-OriginalUser', ('"{0}"' -f $env:USERNAME))
        } else {
            # Rodando por "irm | iex": nao existe arquivo local, entao a janela de administrador baixa o script de novo.
            $who = $env:USERNAME -replace "'", "''"
            $cmd = "`$env:AZART_ORIGINAL_USER='{0}'; iex ((irm '{1}' -UseBasicParsing).TrimStart([char]0xFEFF))" -f $who, $OnlineUrl
            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', ('"{0}"' -f $cmd))
        }
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList
    } catch {
        Write-Host 'Elevação cancelada.' -ForegroundColor Yellow
        Start-Sleep -Seconds 2
    }
    return
}

$Host.UI.RawUI.WindowTitle = "Azart Tweaks v$($script:Version)"

# ============================================================
#  Caminhos e configuracao
# ============================================================
$AZ         = Join-Path $env:ProgramData 'AzartTweaks'
$BK         = Join-Path $AZ 'backup'
$StateFile  = Join-Path $AZ 'state.json'
$LogFile    = Join-Path $AZ 'azart.log'
$LegacyBK   = Join-Path $env:USERPROFILE 'AzartTweaks\backup'
New-Item -ItemType Directory -Path $BK -Force | Out-Null

$script:DryRun = $false
$script:Errors = 0
$script:Ctx    = $null
$script:State  = $null
$script:CurrentTweak = $null

# Servicos de telemetria/diagnostico (NAO inclui Log de Eventos nem o Assistente de Compatibilidade)
$SvcBase = @(
    'DiagTrack', 'dmwappushservice', 'WerSvc', 'MapsBroker', 'RetailDemo', 'Fax',
    'RemoteRegistry', 'lfsvc', 'diagnosticshub.standardcollector.service',
    'NvTelemetryContainer', 'WMPNetworkSvc'
)
# Tarefas agendadas de telemetria: @(caminho, nome)
$TelemetryTasks = @(
    @('\Microsoft\Windows\Application Experience\', 'Microsoft Compatibility Appraiser'),
    @('\Microsoft\Windows\Application Experience\', 'ProgramDataUpdater'),
    @('\Microsoft\Windows\Customer Experience Improvement Program\', 'Consolidator'),
    @('\Microsoft\Windows\Customer Experience Improvement Program\', 'UsbCeip'),
    @('\Microsoft\Windows\DiskDiagnostic\', 'Microsoft-Windows-DiskDiagnosticDataCollector')
)
# Apps pesados em segundo plano (NAO inclui Steam, Discord, antivirus ou sistema)
$AppList = @(
    'chrome', 'msedge', 'firefox', 'opera', 'brave', 'OneDrive', 'Teams', 'ms-teams', 'Skype',
    'Spotify', 'Dropbox', 'GoogleDriveFS', 'Widgets', 'PhoneExperienceHost', 'YourPhone',
    'EpicWebHelper', 'iCloudServices', 'CCXProcess', 'AdobeIPCBroker'
)
$BalancedGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'
$MMProfile    = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'

$script:Banner = @'

    ___   ______  ___   ____  ______   ______ _       __ ______ ___    __ __ _____
   /   | /__  / /   | / __ \/_  __/  /_  __/| |     / // ____//   |  / //_// ___/
  / /| |   / /_/ /| |/ /_/ / / /      / /   | | /| / // __/  / /| | / ,<   \__ \
 / ___ |  / /__/ ___ / _, _/ / /      / /    | |/ |/ // /___ / ___ |/ /| | ___/ /
/_/  |_| /____/_/  |_/_/ |_| /_/      /_/     |__/|__//_____//_/  |_/_/ |_|/____/
'@

# ============================================================
#  Log e saida
# ============================================================
function Write-Log {
    param([string]$Msg, [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Msg
    try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 -ErrorAction Stop } catch { }
}

function Say {
    param([string]$Msg = '', [string]$Color = 'Gray')
    Write-Host $Msg -ForegroundColor $Color
    if ($Msg.Trim()) { Write-Log $Msg.Trim() }
}

function Fail {
    param([string]$Msg)
    $script:Errors++
    Say ('    ! ' + $Msg) 'Red'
    Write-Log $Msg 'ERRO'
}

function Show-Banner {
    Clear-Host
    Write-Host $script:Banner -ForegroundColor Cyan
    Write-Host ''
    Write-Host ('                 Otimizador de desempenho para jogos - v{0} (PowerShell)' -f $script:Version) -ForegroundColor Cyan
    if ($script:DryRun) {
        Write-Host '          *** MODO SIMULAÇÃO ATIVO: nada será alterado ***' -ForegroundColor Yellow
    }
    Write-Host ' ============================================================' -ForegroundColor DarkCyan
    Write-Host ''
}

function Wait-Enter { Read-Host '  Pressione Enter para continuar' | Out-Null }

function Confirm-YN {
    param([string]$Msg, [bool]$Default = $false)
    $suffix = if ($Default) { '[S/n]' } else { '[s/N]' }
    $r = Read-Host ('  {0} {1}' -f $Msg, $suffix)
    if ([string]::IsNullOrWhiteSpace($r)) { return $Default }
    return (@('S', 'SIM', 'Y', 'YES') -contains $r.Trim().ToUpper())
}

# ============================================================
#  Estado / backup por valor
# ============================================================
function New-State {
    @{
        Version   = 2
        Created   = (Get-Date).ToString('s')
        Registry  = (New-Object System.Collections.ArrayList)
        Services  = (New-Object System.Collections.ArrayList)
        Tasks     = (New-Object System.Collections.ArrayList)
        PowerPlan = @{ Original = $null; Azart = $null }
        SystemRestore = @{ EnabledByAzart = $false }
        Baseline  = $null
    }
}

function Import-State {
    $script:State = New-State
    if (-not (Test-Path -LiteralPath $StateFile)) { return }
    try {
        $j = Get-Content -LiteralPath $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($r in @($j.Registry)) { if ($r) { [void]$script:State.Registry.Add($r) } }
        foreach ($s in @($j.Services)) { if ($s) { [void]$script:State.Services.Add($s) } }
        foreach ($t in @($j.Tasks))    { if ($t) { [void]$script:State.Tasks.Add($t) } }
        if ($j.PowerPlan) {
            $script:State.PowerPlan.Original = $j.PowerPlan.Original
            $script:State.PowerPlan.Azart    = $j.PowerPlan.Azart
        }
        if ($j.SystemRestore) { $script:State.SystemRestore.EnabledByAzart = [bool]$j.SystemRestore.EnabledByAzart }
        if ($j.Baseline) { $script:State.Baseline = $j.Baseline }
        if ($j.Created) { $script:State.Created = [string]$j.Created }
    } catch {
        $bad = Join-Path $BK ('state-corrompido-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        try { Move-Item -LiteralPath $StateFile -Destination $bad -Force } catch { }
        Write-Log ('state.json inválido, movido para ' + $bad) 'ERRO'
        $script:State = New-State
    }
}

function Save-State {
    if ($script:DryRun) { return }
    try {
        $script:State | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $StateFile -Encoding UTF8
    } catch {
        Fail ('Não foi possível salvar o backup: ' + $_.Exception.Message)
    }
}

function Test-HasState {
    $s = $script:State
    return ((($s.Registry.Count + $s.Services.Count + $s.Tasks.Count) -gt 0) -or [bool]$s.PowerPlan.Original -or [bool]$s.SystemRestore.EnabledByAzart)
}

# ============================================================
#  Registro (via .NET, 64 bits)
# ============================================================
function ConvertTo-Int32Unchecked {
    param($v)
    return [BitConverter]::ToInt32([BitConverter]::GetBytes([int64]$v), 0)
}

function ConvertTo-RegData {
    # O state.json perde os tipos .NET (byte[] vira lista de numeros, string[] vira object[]).
    # Aqui o valor volta para o tipo que o registro espera, de acordo com o Kind salvo.
    param($Value, [string]$Kind)
    switch ($Kind) {
        'DWord'        { return (ConvertTo-Int32Unchecked $Value) }
        'QWord'        { return [int64]$Value }
        'Binary'       {
            if ($null -eq $Value) { return ,([byte[]]@()) }
            return ,([byte[]]@($Value | ForEach-Object { [byte]$_ }))
        }
        'MultiString'  {
            if ($null -eq $Value) { return ,([string[]]@()) }
            return ,([string[]]@($Value | ForEach-Object { [string]$_ }))
        }
        'ExpandString' { return [string]$Value }
        'String'       { return [string]$Value }
        default        { return $Value }
    }
}

function Get-Hive {
    param([string]$Path)
    $i = $Path.IndexOf('\')
    $h = $Path.Substring(0, $i)
    $sub = $Path.Substring($i + 1)
    switch ($h) {
        'HKLM' { $hive = [Microsoft.Win32.RegistryHive]::LocalMachine }
        'HKCU' { $hive = [Microsoft.Win32.RegistryHive]::CurrentUser }
        default { throw "Hive inválida: $h" }
    }
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Registry64)
    return @($base, $sub)
}

function Get-RegSnapshot {
    param([string]$Path, [string]$Name)
    $base, $sub = Get-Hive $Path
    try {
        $k = $base.OpenSubKey($sub, $false)
        if ($k) {
            try {
                if ($k.GetValueNames() -contains $Name) {
                    return [pscustomobject]@{
                        Existed = $true
                        Value   = $k.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                        Kind    = $k.GetValueKind($Name).ToString()
                    }
                }
            } finally { $k.Close() }
        }
        return [pscustomobject]@{ Existed = $false; Value = $null; Kind = $null }
    } finally { $base.Close() }
}

function Write-RegRaw {
    param([string]$Path, [string]$Name, $Value, [string]$Kind)
    $Value = ConvertTo-RegData $Value $Kind
    $base, $sub = Get-Hive $Path
    try {
        $k = $base.CreateSubKey($sub)
        try { $k.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind) } finally { $k.Close() }
    } finally { $base.Close() }
}

function Remove-RegRaw {
    param([string]$Path, [string]$Name)
    $base, $sub = Get-Hive $Path
    try {
        $k = $base.OpenSubKey($sub, $true)
        if ($k) {
            try { $k.DeleteValue($Name, $false) } finally { $k.Close() }
        }
    } finally { $base.Close() }
}

function Set-RegValue {
    param([string]$Path, [string]$Name, $Value, [string]$Kind = 'DWord')
    try {
        $snap = Get-RegSnapshot $Path $Name
        if ($Kind -eq 'DWord') { $want = ConvertTo-Int32Unchecked $Value } else { $want = [string]$Value }

        if ($snap.Existed -and $snap.Kind -eq $Kind) {
            if ($Kind -eq 'DWord') { $cur = ConvertTo-Int32Unchecked $snap.Value } else { $cur = [string]$snap.Value }
            if ($cur -eq $want) {
                Write-Log "= ${Path}\${Name} já está em $Value"
                return
            }
        }
        if ($script:DryRun) {
            Say "    [simulação] ${Path}\${Name} = $Value" 'DarkYellow'
            return
        }
        $known = @($script:State.Registry | Where-Object { $_.Path -eq $Path -and $_.Name -eq $Name })
        if ($known.Count -eq 0) {
            [void]$script:State.Registry.Add([pscustomobject]@{
                Path = $Path; Name = $Name; Existed = $snap.Existed; Value = $snap.Value; Kind = $snap.Kind; Tweak = $script:CurrentTweak
            })
            Save-State
        }
        Write-RegRaw $Path $Name $Value $Kind
        Write-Log "reg ${Path}\${Name} = $Value"
    } catch {
        Fail ("Falha ao gravar ${Path}\${Name}: " + $_.Exception.Message)
    }
}

# ============================================================
#  Servicos e tarefas
# ============================================================
function Disable-ServiceSafe {
    param([string]$Name)
    $svc = Get-CimInstance Win32_Service -Filter "Name='$Name'" -ErrorAction SilentlyContinue
    if (-not $svc) { Write-Log "serviço $Name não existe neste PC"; return }
    if ($script:DryRun) { Say "    [simulação] desativar serviço $Name" 'DarkYellow'; return }

    $known = @($script:State.Services | Where-Object { $_.Name -eq $Name })
    if ($known.Count -eq 0) {
        switch ($svc.StartMode) {
            'Auto'     { if ($svc.DelayedAutoStart) { $mode = 'delayed-auto' } else { $mode = 'auto' } }
            'Manual'   { $mode = 'demand' }
            'Disabled' { $mode = 'disabled' }
            'Boot'     { $mode = 'boot' }
            'System'   { $mode = 'system' }
            default    { $mode = 'demand' }
        }
        [void]$script:State.Services.Add([pscustomobject]@{
            Name = $Name; Mode = $mode; WasRunning = ($svc.State -eq 'Running'); Tweak = $script:CurrentTweak
        })
        Save-State
    }
    Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue
    $out = sc.exe config $Name start= disabled 2>&1
    if ($LASTEXITCODE -ne 0) {
        Fail ("Não foi possível desativar o serviço $Name (" + (($out | Out-String).Trim()) + ')')
    } else {
        Say "          - $Name" 'Gray'
    }
}

function Disable-TaskSafe {
    param($Task)
    if (-not $Task) { return }
    $label = $Task.TaskPath + $Task.TaskName
    if ($script:DryRun) { Say "    [simulação] desativar tarefa $label" 'DarkYellow'; return }
    $known = @($script:State.Tasks | Where-Object { $_.Path -eq $Task.TaskPath -and $_.Name -eq $Task.TaskName })
    if ($known.Count -eq 0) {
        [void]$script:State.Tasks.Add([pscustomobject]@{
            Path = $Task.TaskPath; Name = $Task.TaskName; WasEnabled = ($Task.State -ne 'Disabled'); Tweak = $script:CurrentTweak
        })
        Save-State
    }
    try {
        Disable-ScheduledTask -TaskPath $Task.TaskPath -TaskName $Task.TaskName -ErrorAction Stop | Out-Null
        Write-Log "tarefa desativada: $label"
    } catch {
        Fail ("Não foi possível desativar a tarefa ${label}: " + $_.Exception.Message)
    }
}

function Invoke-Telemetry {
    Say '          Desativando serviços de telemetria e diagnóstico:' 'Gray'
    foreach ($s in $SvcBase) { Disable-ServiceSafe $s }

    Say '          Desativando tarefas agendadas de telemetria...' 'Gray'
    foreach ($t in $TelemetryTasks) {
        $task = Get-ScheduledTask -TaskPath $t[0] -TaskName $t[1] -ErrorAction SilentlyContinue
        Disable-TaskSafe $task
    }
    if ((Get-Context).HasNvidia) {
        foreach ($task in @(Get-ScheduledTask -TaskName 'NvTm*' -ErrorAction SilentlyContinue)) {
            Disable-TaskSafe $task
        }
        Say '          Tarefas de telemetria da NVIDIA tratadas.' 'Gray'
    }
    Set-RegValue 'HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1
}

# ============================================================
#  Contexto do PC
# ============================================================
function Get-Guid {
    param([string]$Text)
    $m = [regex]::Match($Text, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}')
    if ($m.Success) { return $m.Value }
    return $null
}

function Test-Laptop {
    try {
        $battery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
        if ($battery) { return $true }
        $types = @((Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes)
        foreach ($t in $types) { if (@(8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32) -contains [int]$t) { return $true } }
    } catch { }
    return $false
}

function Get-SystemDiskType {
    try {
        $d = Get-Partition -DriveLetter C -ErrorAction Stop | Get-Disk -ErrorAction Stop |
             Get-PhysicalDisk -ErrorAction Stop | Select-Object -First 1
        $t = [string]$d.MediaType
        if ((@('SSD', 'HDD') -notcontains $t) -and ([string]$d.BusType -eq 'NVMe')) { $t = 'SSD' }
        return $t
    } catch { return 'Unspecified' }
}

function ConvertTo-NvidiaVersion {
    param([string]$Wmi)
    $d = $Wmi -replace '\D', ''
    if ($d.Length -lt 5) { return $Wmi }
    $l = $d.Substring($d.Length - 5)
    return ('{0}.{1}' -f $l.Substring(0, 3), $l.Substring(3))
}

function Get-Context {
    if ($script:Ctx) { return $script:Ctx }
    $gpus  = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name })
    $names = ($gpus | ForEach-Object { $_.Name }) -join ';'

    $cpus    = @(Get-CimInstance Win32_Processor)
    $cpuName = [string](($cpus | Select-Object -First 1).Name)
    $cores   = [int](($cpus | Measure-Object NumberOfCores -Sum).Sum)
    $threads = [int](($cpus | Measure-Object NumberOfLogicalProcessors -Sum).Sum)
    $ramGB   = 0
    try { $ramGB = [int][math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB) } catch { }

    # Intel hibrido (nucleos P + E): 12a geracao em diante (ou Core Ultra) e threads != 2 x nucleos
    $isIntel = [bool]($cpuName -match 'Intel')
    $hybrid  = ($isIntel -and ($cpuName -match 'Core\(TM\)\s*Ultra|i[3579]-1[2-9]\d{2,3}') -and ($threads -ne (2 * $cores)))

    $script:Ctx = [pscustomobject]@{
        Laptop         = (Test-Laptop)
        CpuName        = $cpuName
        Cores          = $cores
        Threads        = $threads
        RamGB          = $ramGB
        IsIntel        = $isIntel
        IntelHybrid    = [bool]$hybrid
        X3D            = [bool]($cpuName -match 'X3D')
        DualCcdX3D     = [bool]($cpuName -match 'Ryzen\s*9.*X3D')
        Gpus           = $gpus
        HasNvidia      = [bool]($names -match 'NVIDIA')
        HasAmdDiscrete = [bool]($names -match 'Radeon.*\b(RX|PRO|VII)\b')
        Rtx40Plus      = [bool]($names -match 'RTX\s*[45]0\d{2}')
        DiskType       = (Get-SystemDiskType)
        Build          = [int](Get-CimInstance Win32_OperatingSystem).BuildNumber
    }
    return $script:Ctx
}

function Test-HagsSupported {
    $ctx = Get-Context
    if ($ctx.Build -lt 19041) { return $false }
    foreach ($g in $ctx.Gpus) {
        if ($g.Name -match 'NVIDIA') {
            if ($g.Name -match 'GTX\s*(10|16)\d\d|RTX|TITAN\s*(V|RTX|X)') {
                try {
                    if ([version](ConvertTo-NvidiaVersion $g.DriverVersion) -ge [version]'451.48') { return $true }
                } catch { }
            }
        } elseif ($g.Name -match 'Radeon.*\bRX\s*(5|6|7|9)\d{3}') {
            return $true
        }
    }
    return $false
}

# ============================================================
#  Verificacao do sistema
# ============================================================
function Show-Scan {
    Say '  [ VERIFICAÇÃO DO SISTEMA ]' 'Cyan'
    Say ''
    $ctx = Get-Context

    $os = Get-CimInstance Win32_OperatingSystem
    Say ('  SO    : {0} (build {1})' -f $os.Caption.Trim(), $os.BuildNumber) 'White'
    if ($ctx.Laptop) { Say '  Tipo  : Notebook' 'White' } else { Say '  Tipo  : Desktop' 'White' }

    foreach ($c in @(Get-CimInstance Win32_Processor)) {
        Say ('  CPU   : {0} | {1} núcleos / {2} threads | {3} MHz' -f $c.Name.Trim(), $c.NumberOfCores, $c.NumberOfLogicalProcessors, $c.MaxClockSpeed) 'White'
    }

    $m = @(Get-CimInstance Win32_PhysicalMemory)
    if ($m.Count -gt 0) {
        $totalGB = [math]::Round((($m | Measure-Object Capacity -Sum).Sum) / 1GB)
        $rated   = ($m | Measure-Object Speed -Maximum).Maximum
        $cfg     = ($m | Measure-Object ConfiguredClockSpeed -Minimum).Minimum
        switch ([int]$m[0].SMBIOSMemoryType) {
            26      { $type = 'DDR4' }
            34      { $type = 'DDR5' }
            24      { $type = 'DDR3' }
            default { $type = 'RAM' }
        }
        Say ('  RAM   : {0} GB {1} | {2} pente(s) | configurada a {3} MHz (nominal {4} MHz)' -f $totalGB, $type, $m.Count, $cfg, $rated) 'White'
        if ($totalGB -lt 16) { Say '          ATENÇÃO: menos de 16 GB de RAM pode limitar jogos modernos.' 'Yellow' }
        if ($m.Count -eq 1)  { Say '          DICA: 2 pentes (dual channel) dão mais desempenho que 1 pente.' 'Yellow' }
        if ($cfg -and $rated -and ($cfg -lt $rated)) {
            Say '          ATENÇÃO: a RAM roda abaixo da velocidade nominal. Ative o XMP/EXPO na BIOS (ganho real de FPS).' 'Yellow'
        }
    }

    foreach ($g in $ctx.Gpus) {
        $drv = $g.DriverVersion
        if ($g.Name -match 'NVIDIA') { $drv = '{0} (Windows {1})' -f (ConvertTo-NvidiaVersion $g.DriverVersion), $g.DriverVersion }
        Say ('  GPU   : {0} | Driver {1}' -f $g.Name, $drv) 'White'
    }
    $first = $ctx.Gpus | Select-Object -First 1
    if ($first) {
        if ($first.Name -match 'NVIDIA')            { Say '  DICA  : mantenha o driver NVIDIA atualizado (site da NVIDIA).' 'Yellow' }
        elseif ($first.Name -match 'AMD|Radeon')    { Say '  DICA  : mantenha o driver AMD Adrenalin atualizado (site da AMD).' 'Yellow' }
        elseif ($first.Name -match 'Intel')         { Say '  DICA  : GPU Intel listada primeiro. Em notebook, confira se o jogo usa a GPU dedicada.' 'Yellow' }
    }

    $disks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
    foreach ($d in $disks) {
        Say ('  Disco : {0} | {1} | {2} | {3} GB' -f $d.FriendlyName, $d.MediaType, $d.BusType, [math]::Round($d.Size / 1GB)) 'White'
    }
    Say ('  Disco do sistema (C:): {0}' -f $ctx.DiskType) 'White'
    if ($ctx.DiskType -eq 'HDD') { Say '          DICA: instale seus jogos em SSD para carregar mais rápido.' 'Yellow' }

    $ld = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction SilentlyContinue
    if ($ld) {
        $free = [math]::Round($ld.FreeSpace / 1GB)
        Say ('  Espaço livre em C: {0} GB' -f $free) 'White'
        if ($free -lt 30) { Say '          ATENÇÃO: pouco espaço livre em C: pode prejudicar o desempenho.' 'Yellow' }
    }

    $plan = (powercfg /getactivescheme | Out-String)
    $pn = [regex]::Match($plan, '\((.+)\)')
    if ($pn.Success) { Say ('  Plano de energia ativo: {0}' -f $pn.Groups[1].Value) 'White' }

    try {
        $dg = Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard -ErrorAction Stop
        $vbs  = ($dg.VirtualizationBasedSecurityStatus -eq 2)
        $hvci = (@($dg.SecurityServicesRunning) -contains 2)
        if ($vbs -or $hvci) {
            Say '  Segurança: VBS/Integridade de Memória (HVCI) ATIVA.' 'White'
            Say '          Em alguns PCs isso reduz o FPS. O script NÃO desativa (é uma proteção de segurança);' 'Yellow'
            Say '          se quiser testar, desative em Segurança do Windows > Isolamento do núcleo.' 'Yellow'
        } else {
            Say '  Segurança: VBS/HVCI desativada.' 'White'
        }
    } catch { }

    $fs = Get-RegSnapshot 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
    if ($fs.Existed -and [int]$fs.Value -eq 1) {
        Say '  Inicialização Rápida: ATIVADA. "Desligar" não aplica tudo; use sempre "Reiniciar".' 'Yellow'
    }
}

# ============================================================
#  Tweaks
# ============================================================
function Test-RestoreEnabled {
    # Heuristica: com a Restauracao do Sistema ligada, RPSessionInterval fica em 1 neste caminho.
    $snap = Get-RegSnapshot 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' 'RPSessionInterval'
    return ($snap.Existed -and ([int]$snap.Value -eq 1))
}

function New-RestorePoint {
    if ($script:DryRun) {
        Say '    [simulação] criaria um ponto de restauração (perguntando antes de ligar a Restauração do Sistema, se estiver desligada)' 'DarkYellow'
        return
    }

    if (-not (Test-RestoreEnabled)) {
        Say '          A Restauração do Sistema parece estar desligada em C:.' 'Yellow'
        Say '          Para criar o ponto, o Azart precisa ligá-la. Ela continua ligada depois;' 'Yellow'
        Say '          ao desfazer este item você poderá escolher desligá-la de novo.' 'Yellow'
        if (-not (Confirm-YN 'Ligar a Restauração do Sistema em C:?' $true)) {
            Say '          Pulado (o backup por valor continua protegendo o "Desfazer").' 'Gray'
            return
        }
        try {
            Enable-ComputerRestore -Drive ($env:SystemDrive + '\') -ErrorAction Stop
            $script:State.SystemRestore.EnabledByAzart = $true
            Save-State
        } catch {
            Fail ('Não foi possível ligar a Restauração do Sistema: ' + $_.Exception.Message)
            return
        }
    }

    $rk = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $rn = 'SystemRestorePointCreationFrequency'
    $snap = Get-RegSnapshot $rk $rn
    try {
        Write-RegRaw $rk $rn 0 'DWord'
        Checkpoint-Computer -Description 'Azart Tweaks' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Say '          Ponto de restauração criado.' 'Green'
    } catch {
        Say ('          Não foi possível criar o ponto de restauração: ' + $_.Exception.Message) 'Yellow'
        Say '          Seguindo com o backup por valor (suficiente para o "Desfazer").' 'Yellow'
    } finally {
        try {
            if ($snap.Existed) { Write-RegRaw $rk $rn $snap.Value $snap.Kind } else { Remove-RegRaw $rk $rn }
        } catch { }
    }
}

function Set-PerformancePlan {
    if ($script:DryRun) { Say '    [simulação] criaria/ativaria o plano "Azart Ultimate Performance"' 'DarkYellow'; return }

    $cur = Get-Guid ((powercfg /getactivescheme) | Out-String)
    $azart = $null
    foreach ($line in @(powercfg /list)) {
        if ($line -match 'Azart Ultimate') { $azart = Get-Guid $line }
    }
    if (-not $azart) {
        # Tenta Ultimate Performance; se nao existir, duplica Alto Desempenho (nunca altera planos nativos)
        foreach ($src in @('e9a42b02-d5df-448d-aa00-03f14749eb61', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')) {
            $out = (powercfg -duplicatescheme $src 2>&1) | Out-String
            $g = Get-Guid $out
            if (($LASTEXITCODE -eq 0) -and $g -and ($g -ne $src)) {
                $azart = $g
                powercfg -changename $azart 'Azart Ultimate Performance' 'Criado pelo Azart Tweaks' | Out-Null
                if ($src -ne 'e9a42b02-d5df-448d-aa00-03f14749eb61') {
                    Say '          Desempenho Máximo indisponível neste PC; usando cópia do plano Alto Desempenho.' 'Yellow'
                }
                break
            }
        }
    }
    if (-not $azart) {
        Fail 'Nenhum plano de alto desempenho disponível (comum em notebooks com Modern Standby).'
        return
    }

    if (-not $script:State.PowerPlan.Original) {
        if ($cur -and ($cur -ne $azart)) { $script:State.PowerPlan.Original = $cur } else { $script:State.PowerPlan.Original = $BalancedGuid }
    }
    $script:State.PowerPlan.Azart = $azart
    Save-State

    powercfg /setacvalueindex $azart SUB_PROCESSOR PROCTHROTTLEMIN 100 | Out-Null
    powercfg /setacvalueindex $azart SUB_PROCESSOR CPMINCORES 100 | Out-Null
    powercfg /setactive $azart | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'powercfg não conseguiu ativar o plano.' } else { Say '          Plano "Azart Ultimate Performance" ativo.' 'Green' }
}

function Clear-TempFiles {
    $limit = (Get-Date).AddDays(-2)
    $total = 0L
    foreach ($p in @($env:TEMP, (Join-Path $env:SystemRoot 'Temp'))) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $files = @(Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue |
                   Where-Object { ($_.LastWriteTime -lt $limit) -and (-not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)) })
        foreach ($f in $files) {
            $total += $f.Length
            if (-not $script:DryRun) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
        }
        if (-not $script:DryRun) {
            Get-ChildItem -LiteralPath $p -Recurse -Force -Directory -ErrorAction SilentlyContinue |
                Sort-Object { $_.FullName.Length } -Descending |
                Where-Object { ($_.LastWriteTime -lt $limit) -and (-not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue)) } |
                Remove-Item -Force -ErrorAction SilentlyContinue
        }
    }
    if ($script:DryRun) {
        Say ('    [simulação] liberaria até {0:N0} MB em temporários com mais de 2 dias' -f ($total / 1MB)) 'DarkYellow'
    } else {
        Say ('          Temporários com mais de 2 dias removidos (~{0:N0} MB).' -f ($total / 1MB)) 'Gray'
    }
    if (-not $script:DryRun) {
        try { Clear-DnsClientCache -ErrorAction Stop; Say '          Cache DNS limpo.' 'Gray' } catch { Write-Log ('DNS: ' + $_.Exception.Message) 'AVISO' }
    }
}

function Get-HeavyApps {
    @(Get-Process -ErrorAction SilentlyContinue | Where-Object { ($AppList -contains $_.ProcessName) -and ($_.Id -ne $PID) })
}

function Show-AppGroups {
    param($Procs)
    $Procs | Group-Object ProcessName | ForEach-Object {
        Say ('    - {0} [{1} processo(s)]' -f $_.Name, $_.Count) 'Gray'
    }
}

function Close-HeavyApps {
    $procs = @(Get-HeavyApps)
    if ($procs.Count -eq 0) { Say '          Nenhum app pesado em execução.' 'Gray'; return }
    Show-AppGroups $procs
    if ($script:DryRun) { Say '    [simulação] pediria para fechar os apps acima' 'DarkYellow'; return }

    foreach ($p in $procs) {
        try { if ([int64]$p.MainWindowHandle -ne 0) { [void]$p.CloseMainWindow() } } catch { }
    }
    Say '          Pedi para os apps fecharem normalmente; aguardando 6 s...' 'Gray'
    Start-Sleep -Seconds 6
    $left = @(Get-HeavyApps)
    if ($left.Count -gt 0) {
        Say '          Ainda abertos:' 'Yellow'
        Show-AppGroups $left
        if (Confirm-YN 'Forçar o fechamento? Dados não salvos serão PERDIDOS.' $false) {
            $left | Stop-Process -Force -ErrorAction SilentlyContinue
            Say '          Apps encerrados à força.' 'Gray'
        } else {
            Say '          Mantidos abertos.' 'Gray'
        }
    } else {
        Say '          Apps fechados normalmente.' 'Green'
    }
}

function Show-GpuTips {
    $ctx = Get-Context
    $shown = $false
    if ($ctx.HasNvidia) {
        $shown = $true
        Say '          GPU NVIDIA - configure no Painel de Controle da NVIDIA (Gerenciar configurações 3D):' 'Cyan'
        Say '            - Modo de gerenciamento de energia : Preferir desempenho máximo' 'Gray'
        Say '            - Modo de baixa latência           : Ativado (Ultra só se a GPU for o limite)' 'Gray'
        Say '            - Qualidade da filtragem de textura: Alto desempenho' 'Gray'
        Say '            - Sincronização vertical           : Desligada (use G-SYNC se o monitor suportar)' 'Gray'
        Say '            - Taxa de atualização preferida    : Máxima disponível' 'Gray'
    }
    if ($ctx.HasAmdDiscrete) {
        $shown = $true
        Say '          GPU AMD - configure no AMD Software Adrenalin:' 'Cyan'
        Say '            - Radeon Anti-Lag                  : Ativado' 'Gray'
        Say '            - Radeon Chill                     : Desativado' 'Gray'
        Say '            - Aguardar atualização vertical    : Desativado (use FreeSync se o monitor suportar)' 'Gray'
        Say '            - Qualidade da filtragem de textura: Desempenho' 'Gray'
        Say '            - Mantenha também o driver de chipset da AMD atualizado' 'Gray'
    }
    if (-not $shown) { Say '          Nenhuma GPU dedicada NVIDIA/AMD detectada; sem dicas específicas.' 'Gray' }
}

# ------------------------------------------------------------
#  Medicao antes/depois
# ------------------------------------------------------------
function Get-Metrics {
    $os = Get-CimInstance Win32_OperatingSystem
    [pscustomobject]@{
        When            = (Get-Date).ToString('s')
        RamUsedMB       = [int][math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1024)
        Processes       = @(Get-Process -ErrorAction SilentlyContinue).Count
        ServicesRunning = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' }).Count
    }
}

function Show-MetricsComparison {
    param($Before, $After)
    $rows = @(
        @('RAM em uso (MB)',      'RamUsedMB'),
        @('Processos',            'Processes'),
        @('Serviços em execução', 'ServicesRunning')
    )
    if ($Before) {
        Say ('  {0,-24}{1,10}{2,10}{3,10}' -f '', 'Antes', 'Agora', 'Dif.') 'White'
        foreach ($r in $rows) {
            $vOld = [int]$Before.($r[1])
            $vNew = [int]$After.($r[1])
            Say ('  {0,-24}{1,10}{2,10}{3,10}' -f $r[0], $vOld, $vNew, ('{0:+#;-#;0}' -f ($vNew - $vOld))) 'Gray'
        }
        Say ('  Medição "antes": {0}' -f $Before.When) 'DarkGray'
    } else {
        foreach ($r in $rows) { Say ('  {0,-24}{1,10}' -f $r[0], [int]$After.($r[1])) 'Gray' }
    }
    Say ''
    Say '  Isto mede a carga em segundo plano, não FPS. Os números oscilam com o que está aberto;' 'DarkGray'
    Say '  para uma comparação justa, meça logo após reiniciar o PC.' 'DarkGray'
}

# ------------------------------------------------------------
#  Programas de inicializacao (somente leitura)
# ------------------------------------------------------------
function Get-StartupEntries {
    $items = New-Object System.Collections.ArrayList
    foreach ($c in @(Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue)) {
        $loc = [string]$c.Location
        if ($loc -match 'WOW6432Node') { $sub = 'Run32' }
        elseif ($loc -match 'Startup')  { $sub = 'StartupFolder' }
        else                            { $sub = 'Run' }
        if (($loc -match '^HKU') -or ($loc -eq 'Startup')) { $root = 'HKCU' } else { $root = 'HKLM' }

        # Melhor esforco: o Gerenciador de Tarefas guarda ativado/desativado em StartupApproved
        # (primeiro byte par = ativo, impar = desativado). Sem registro, considera ativo.
        $active = $true
        try {
            $snap = Get-RegSnapshot ($root + '\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\' + $sub) ([string]$c.Name)
            if ($snap.Existed -and ($snap.Value -is [byte[]]) -and ($snap.Value.Length -gt 0)) {
                if (($snap.Value[0] -band 1) -eq 1) { $active = $false }
            }
        } catch { }
        [void]$items.Add([pscustomobject]@{
            Name = [string]$c.Name; Command = [string]$c.Command; Location = $loc; Active = $active
        })
    }
    return $items
}

function Show-Startup {
    Say '  [ PROGRAMAS DE INICIALIZAÇÃO (somente leitura) ]' 'Cyan'
    Say ''
    $all = @(Get-StartupEntries | Sort-Object Name)
    if ($all.Count -eq 0) {
        Say '  Nenhum programa de inicialização encontrado por este método.' 'Gray'
    } else {
        $on = @($all | Where-Object { $_.Active })
        Say ('  {0} ativo(s) e {1} desativado(s) no Gerenciador de Tarefas:' -f $on.Count, ($all.Count - $on.Count)) 'White'
        Say ''
        foreach ($e in $all) {
            $cmd = $e.Command
            if ($cmd.Length -gt 60) { $cmd = $cmd.Substring(0, 57) + '...' }
            if ($e.Active) { Say ('   [ativo]      {0}  ->  {1}' -f $e.Name, $cmd) 'White' }
            else           { Say ('   [desativado] {0}' -f $e.Name) 'DarkGray' }
        }
    }
    Say ''
    Say '  A lista é um levantamento aproximado: alguns apps iniciam por tarefa agendada ou pela Loja.' 'DarkGray'
    Say '  O Azart NÃO altera nada aqui. Para desativar itens: Gerenciador de Tarefas (Ctrl+Shift+Esc)' 'Gray'
    Say '  > Aplicativos de inicialização. Desative o que você não precisa a cada boot (veja a coluna "Impacto").' 'Gray'
    Say ''
    if (Confirm-YN 'Abrir o Gerenciador de Tarefas agora?' $false) {
        try { Start-Process taskmgr.exe } catch { Fail ('Não foi possível abrir o Gerenciador de Tarefas: ' + $_.Exception.Message) }
    }
}

# ------------------------------------------------------------
#  Otimizacoes para jogos em janela (Win11 22H2+)
# ------------------------------------------------------------
function Set-WindowedGameOptimizations {
    if ((Get-Context).Build -lt 22621) {
        Say '          Requer Windows 11 22H2 (build 22621) ou superior: não alterado.' 'Yellow'
        return
    }
    $path = 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences'
    $name = 'DirectXUserGlobalSettings'
    $cur  = Get-RegSnapshot $path $name

    # O valor guarda varias opcoes no formato "Chave=Valor;". Preserva as outras e altera so a nossa.
    $parts = New-Object System.Collections.ArrayList
    $found = $false
    if ($cur.Existed -and ($cur.Kind -eq 'String') -and $cur.Value) {
        foreach ($seg in ([string]$cur.Value -split ';')) {
            $seg = $seg.Trim()
            if (-not $seg) { continue }
            if ($seg -match '^SwapEffectUpgradeEnable\s*=') { [void]$parts.Add('SwapEffectUpgradeEnable=1'); $found = $true }
            else { [void]$parts.Add($seg) }
        }
    }
    if (-not $found) { [void]$parts.Add('SwapEffectUpgradeEnable=1') }
    $new = (($parts | ForEach-Object { $_ + ';' }) -join '')
    Set-RegValue $path $name $new 'String'
}

# ------------------------------------------------------------
#  Lista de otimizacoes
# ------------------------------------------------------------
function Get-Tweaks {
    $tweaks = @(
        @{ Key = 'restore'; Name = 'Criar ponto de restauração'; Default = $true
           Note = 'Se a Restauração do Sistema estiver desligada, o Azart pergunta antes de ligá-la.'
           Action = { New-RestorePoint } },

        @{ Key = 'power'; Name = 'Plano de energia: Desempenho Máximo'; Default = $true
           Note = 'Cria um plano próprio (não altera os do Windows). CPU em clock máximo e todos os núcleos ativos: o ganho de FPS costuma ser pequeno e a temperatura em repouso sobe. Em notebook, pergunta antes.'
           Action = {
               if ((Get-Context).Laptop) {
                   if (-not (Confirm-YN 'Notebook detectado: este plano aumenta calor e consumo na tomada. Aplicar?' $false)) {
                       Say '          Pulado.' 'Gray'; return
                   }
               }
               Set-PerformancePlan
               if ((Get-Context).CpuName -match 'Ryzen') {
                   Say '          Dica: em alguns Ryzen o plano Equilibrado da AMD rende igual ou melhor. Compare antes de manter.' 'Yellow'
               }
           } },

        @{ Key = 'gamemode'; Name = 'Ativar Modo de Jogo'; Default = $true; Note = ''
           Action = {
               Set-RegValue 'HKCU\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
               Set-RegValue 'HKCU\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
           } },

        @{ Key = 'gamedvr'; Name = 'Desativar Game DVR (gravação em segundo plano)'; Default = $true; Note = ''
           Action = {
               Set-RegValue 'HKCU\System\GameConfigStore' 'GameDVR_Enabled' 0
               Set-RegValue 'HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0
               Set-RegValue 'HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'HistoricalCaptureEnabled' 0
               Set-RegValue 'HKLM\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0
           } },

        @{ Key = 'gamebar'; Name = 'Desativar pop-ups do Xbox Game Bar'; Default = $true
           Note = 'Tira a dica de início de jogo e o atalho do botão Xbox do controle. O Modo de Jogo continua ligado.'
           Action = {
               Set-RegValue 'HKCU\Software\Microsoft\GameBar' 'ShowStartupPanel' 0
               Set-RegValue 'HKCU\Software\Microsoft\GameBar' 'UseNexusForGameBarEnabled' 0
           } },

        @{ Key = 'fso'; Name = 'Desativar otimizações de tela cheia (global)'; Default = $false
           Note = 'OPCIONAL: no Windows 11 pode piorar latência/frametime em vez de melhorar. Teste antes de manter.'
           Action = {
               Set-RegValue 'HKCU\System\GameConfigStore' 'GameDVR_FSEBehaviorMode' 2
               Set-RegValue 'HKCU\System\GameConfigStore' 'GameDVR_HonorUserFSEBehaviorMode' 1
               Set-RegValue 'HKCU\System\GameConfigStore' 'GameDVR_DXGIHonorFSEWindowsCompatible' 1
               Set-RegValue 'HKCU\System\GameConfigStore' 'GameDVR_EFSEFeatureFlags' 0
           } },

        @{ Key = 'hags'; Name = 'Agendamento de GPU acelerado por hardware (HAGS)'; Default = $false
           Note = 'OPCIONAL: o resultado varia de PC para PC (às vezes piora). Teste antes de manter. Só é aplicado se GPU/driver forem compatíveis (NVIDIA GTX 10+/driver 451.48+, AMD RX 5000+).'
           Action = {
               if (Test-HagsSupported) {
                   Set-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2
               } else {
                   Say '          GPU/driver sem suporte confirmado ao HAGS: não alterado.' 'Yellow'
               }
           } },

        @{ Key = 'swapeffect'; Name = 'Otimizações para jogos em janela (Windows 11 22H2+)'; Default = $false
           Note = 'OPCIONAL: ajuda jogos DirectX 10/11 em janela ou sem borda (Configurações > Sistema > Tela > Elementos gráficos).'
           Action = { Set-WindowedGameOptimizations } },

        @{ Key = 'mpo'; Name = 'Desativar MPO (Multiplane Overlay)'; Default = $false
           Note = 'OPCIONAL: só para quem tem microtravamentos, tela piscando ou tela preta em jogos (NVIDIA/AMD). Nos demais PCs não traz ganho. Precisa reiniciar.'
           Action = { Set-RegValue 'HKLM\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode' 5 } },

        @{ Key = 'mmcss'; Name = 'Prioridade multimídia para jogos (MMCSS)'; Default = $true
           Note = 'Efeito pequeno (poucos jogos usam a tarefa "Games" do MMCSS), mas inofensivo e reversível.'
           Action = {
               Set-RegValue $MMProfile 'NetworkThrottlingIndex' 4294967295
               Set-RegValue $MMProfile 'SystemResponsiveness' 10
               Set-RegValue "$MMProfile\Tasks\Games" 'GPU Priority' 8
               Set-RegValue "$MMProfile\Tasks\Games" 'Priority' 6
               Set-RegValue "$MMProfile\Tasks\Games" 'Scheduling Category' 'High' 'String'
               Set-RegValue "$MMProfile\Tasks\Games" 'SFIO Priority' 'High' 'String'
           } },

        @{ Key = 'prisep'; Name = 'Separação de prioridade de CPU (Win32PrioritySeparation = 38)'; Default = $false
           Note = 'OPCIONAL: efeito praticamente nulo em testes e muda a divisão de CPU entre 1º e 2º plano (OBS e Discord podem sofrer).'
           Action = { Set-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation' 38 } },

        @{ Key = 'powerthrottle'; Name = 'Desativar Power Throttling'; Default = $false
           Note = 'Impede o Windows de reduzir o clock de apps em segundo plano (OBS, Discord). Em notebook aumenta consumo e calor; o perfil automático só marca em desktop.'
           Action = { Set-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' 'PowerThrottlingOff' 1 } },

        @{ Key = 'pagingexec'; Name = 'Manter o núcleo do Windows na RAM (DisablePagingExecutive)'; Default = $false
           Note = 'Só vale com RAM de sobra (16 GB ou mais): evita que drivers e o kernel sejam paginados para o disco. Efeito pequeno.'
           Action = { Set-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'DisablePagingExecutive' 1 } },

        @{ Key = 'timerres'; Name = 'Resolução de timer global (Windows 11)'; Default = $false
           Note = 'OPCIONAL: restaura o comportamento antigo do timer (um programa que pede 1 ms vale para o sistema todo). Pode ajudar o frametime em alguns jogos, mas aumenta o consumo; teste antes de manter.'
           Action = {
               if ((Get-Context).Build -lt 22000) { Say '          Requer Windows 11: não alterado.' 'Yellow'; return }
               Set-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' 'GlobalTimerResolutionRequests' 1
           } },

        @{ Key = 'mouse'; Name = 'Desativar aceleração do mouse'; Default = $true
           Note = 'Vale após sair e entrar na sessão (ou reiniciar).'
           Action = {
               Set-RegValue 'HKCU\Control Panel\Mouse' 'MouseSpeed' '0' 'String'
               Set-RegValue 'HKCU\Control Panel\Mouse' 'MouseThreshold1' '0' 'String'
               Set-RegValue 'HKCU\Control Panel\Mouse' 'MouseThreshold2' '0' 'String'
           } },

        @{ Key = 'bgapps'; Name = 'Desativar apps em segundo plano (Loja)'; Default = $false
           Note = 'OPCIONAL: pode quebrar notificações de apps da Loja; no Windows 11 o controle é por app, então o efeito é incerto.'
           Action = { Set-RegValue 'HKCU\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 1 } },

        @{ Key = 'transparency'; Name = 'Desativar efeito de transparência'; Default = $false
           Note = 'OPCIONAL: é só visual e o ganho é pequeno; muda a aparência do Windows.'
           Action = { Set-RegValue 'HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0 } },

        @{ Key = 'nettcp'; Name = 'Rede: reduzir latência TCP (TcpAckFrequency / TCPNoDelay)'; Default = $false
           Note = 'OPCIONAL: só afeta jogos que usam TCP (a maioria usa UDP, sem efeito). Aplicado nos adaptadores de rede físicos ativos.'
           Action = {
               $base  = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
               $guids = @()
               try { $guids = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { $_.InterfaceGuid }) } catch { }
               if ($guids.Count -eq 0) { Say '          Nenhum adaptador de rede físico ativo encontrado: não alterado.' 'Yellow'; return }
               foreach ($g in $guids) {
                   Set-RegValue ($base + '\' + $g) 'TcpAckFrequency' 1
                   Set-RegValue ($base + '\' + $g) 'TCPNoDelay' 1
               }
           } },

        @{ Key = 'notif'; Name = 'Silenciar notificações do Windows (pop-ups)'; Default = $false
           Note = 'OPCIONAL: evita pop-ups no meio do jogo. Você deixa de ver avisos do Windows e de apps da Loja.'
           Action = { Set-RegValue 'HKCU\Software\Microsoft\Windows\CurrentVersion\PushNotifications' 'ToastEnabled' 0 } },

        @{ Key = 'temp'; Name = 'Limpar temporários (> 2 dias) e cache DNS'; Default = $true; Note = ''
           Action = { Clear-TempFiles } },

        @{ Key = 'telemetry'; Name = 'Telemetria: serviços, tarefas e relatório de erros'; Default = $true
           Note = 'O Log de Eventos e o Assistente de Compatibilidade NÃO são desativados.'
           Action = { Invoke-Telemetry } },

        @{ Key = 'telpolicy'; Name = 'Política de telemetria (AllowTelemetry = 0)'; Default = $false
           Note = 'OPCIONAL: em Windows Home/Pro vale como "Básico" e mostra "gerenciado pela organização" nas Configurações.'
           Action = { Set-RegValue 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0 } },

        @{ Key = 'sysmain'; Name = 'Desativar SysMain (Superfetch) se C: for SSD'; Default = $false
           Note = 'OPCIONAL: ganho mínimo em SSD.'
           Action = {
               if ((Get-Context).DiskType -eq 'SSD') { Disable-ServiceSafe 'SysMain' }
               else { Say '          C: não é SSD: SysMain mantido.' 'Gray' }
           } },

        @{ Key = 'trim'; Name = 'TRIM no disco C: (se SSD)'; Default = $true; Note = ''
           Action = {
               $dt = (Get-Context).DiskType
               if ($dt -eq 'SSD') {
                   if ($script:DryRun) { Say '    [simulação] executaria Optimize-Volume -ReTrim em C:' 'DarkYellow'; return }
                   try { Optimize-Volume -DriveLetter C -ReTrim -ErrorAction Stop | Out-Null; Say '          TRIM executado.' 'Gray' }
                   catch { Fail ('TRIM falhou: ' + $_.Exception.Message) }
               } else {
                   Say ('          Disco do sistema: {0}; TRIM não necessário.' -f $dt) 'Gray'
               }
           } },

        @{ Key = 'faststart'; Name = 'Desativar Inicialização Rápida'; Default = $false
           Note = 'OPCIONAL: faz "Desligar" aplicar tudo de verdade (sem precisar reiniciar).'
           Action = { Set-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 } },

        @{ Key = 'closeapps'; Name = 'Fechar apps pesados em segundo plano agora'; Default = $false
           Note = 'Tenta fechar normalmente primeiro; só força com a sua confirmação.'
           Action = { Close-HeavyApps } },

        @{ Key = 'gputips'; Name = 'Dicas da placa de vídeo (informativo)'; Default = $true; Note = ''
           Action = { Show-GpuTips } }
    )
    $n = 0
    foreach ($t in $tweaks) { $n++; $t.Id = $n }
    return $tweaks
}

# ------------------------------------------------------------
#  Perfil automatico: escolhe as otimizacoes que combinam com ESTE PC
# ------------------------------------------------------------
function Get-AutoProfile {
    $ctx = Get-Context
    $sel = @{}
    foreach ($t in (Get-Tweaks)) { $sel[[string]$t.Key] = [bool]$t.Default }
    $notes = New-Object System.Collections.ArrayList

    # --- Energia / CPU ---
    if ($ctx.Laptop) {
        $sel['power'] = $false
        $sel['powerthrottle'] = $false
        [void]$notes.Add('Notebook: plano Desempenho Máximo e Power Throttling não selecionados (preserva bateria e temperatura).')
    } else {
        $sel['powerthrottle'] = $true
        [void]$notes.Add('Desktop: Power Throttling desativado (o Windows não limita o clock de OBS, Discord e afins).')
    }
    if ($ctx.X3D) {
        $sel['power'] = $false
        [void]$notes.Add('Ryzen X3D: plano Equilibrado + driver de chipset da AMD costuma render igual com menos calor; Desempenho Máximo não selecionado.')
        if ($ctx.DualCcdX3D) {
            $sel['gamedvr'] = $false
            $sel['gamebar'] = $false
            [void]$notes.Add('Ryzen 9 X3D (2 CCDs): Modo de Jogo e Xbox Game Bar ficam intactos, pois a AMD usa o Game Bar para escolher os núcleos com 3D V-Cache.')
        }
    }
    if ($ctx.IntelHybrid) {
        if ($ctx.Build -lt 22000) {
            [void]$notes.Add('Intel híbrido (núcleos P+E) no Windows 10: o agendador funciona melhor no Windows 11; considere atualizar.')
        } else {
            [void]$notes.Add('Intel híbrido (núcleos P+E): o Windows 11 já distribui bem os núcleos; Modo de Jogo mantido ligado.')
        }
    }

    # --- Memoria ---
    if ($ctx.RamGB -ge 16) {
        $sel['pagingexec'] = $true
        [void]$notes.Add(('RAM de {0} GB: núcleo do Windows mantido na RAM (DisablePagingExecutive).' -f $ctx.RamGB))
    } elseif ($ctx.RamGB -gt 8) {
        [void]$notes.Add(('RAM de {0} GB: DisablePagingExecutive não é aplicado (precisa de folga de memória).' -f $ctx.RamGB))
    } elseif ($ctx.RamGB -gt 0) {
        $sel['bgapps'] = $true
        $sel['transparency'] = $true
        [void]$notes.Add(('Pouca RAM ({0} GB): apps em segundo plano da Loja e transparência desativados para liberar memória.' -f $ctx.RamGB))
    }

    # --- GPU ---
    if (-not ($ctx.HasNvidia -or $ctx.HasAmdDiscrete)) {
        $sel['transparency'] = $true
        [void]$notes.Add('Sem GPU dedicada: efeito de transparência desativado (alivia a GPU integrada).')
    }
    if ($ctx.Rtx40Plus -and (Test-HagsSupported)) {
        $sel['hags'] = $true
        [void]$notes.Add('RTX série 40/50: HAGS ativado (necessário para o Frame Generation do DLSS).')
    } elseif (Test-HagsSupported) {
        [void]$notes.Add('HAGS não selecionado: o resultado varia de PC para PC; teste manualmente se quiser.')
    }

    # --- Windows ---
    if ($ctx.Build -ge 22621) {
        $sel['swapeffect'] = $true
        [void]$notes.Add('Windows 11 22H2+: otimizações para jogos em janela ativadas (DirectX 10/11 em janela ou sem borda).')
    }

    # --- Disco ---
    if ($ctx.DiskType -eq 'HDD') {
        $sel['trim'] = $false
        [void]$notes.Add('C: é HDD: SysMain mantido ligado (ajuda em HDD) e TRIM ignorado. Instale os jogos em SSD se puder.')
    }

    return [pscustomobject]@{ Selected = $sel; Notes = @($notes) }
}

function Show-AutoProfile {
    $p = Get-AutoProfile
    Say '  [ PERFIL RECOMENDADO PARA ESTE PC ]' 'Cyan'
    Say ''
    foreach ($t in (Get-Tweaks)) {
        if ($p.Selected[[string]$t.Key]) { Say ('   [x] {0}' -f $t.Name) 'White' }
    }
    Say ''
    foreach ($n in $p.Notes) { Say ('   - ' + $n) 'Gray' }
}

# Executa UMA otimizacao pelo codigo da lista (usado pelos atalhos do menu: mesmo codigo, mesmo backup).
function Invoke-SingleTweak {
    param([string]$Key)
    $t = Get-Tweaks | Where-Object { $_.Key -eq $Key } | Select-Object -First 1
    if (-not $t) { Fail ('Otimização desconhecida: ' + $Key); return }
    $script:CurrentTweak = $t.Key
    try { & $t.Action }
    catch { Fail ($t.Name + ': ' + $_.Exception.Message) }
    finally { $script:CurrentTweak = $null }
    Save-State
}

# ============================================================
#  Fluxos do menu
# ============================================================
function Invoke-Optimize {
    param([switch]$Auto)
    $null = Get-Context
    $tweaks = Get-Tweaks
    $sel = @{}
    foreach ($t in $tweaks) { $sel[[int]$t.Id] = [bool]$t.Default }
    $profNotes = $null
    if ($Auto) {
        $prof = Get-AutoProfile
        foreach ($t in $tweaks) { $sel[[int]$t.Id] = [bool]$prof.Selected[[string]$t.Key] }
        $profNotes = $prof.Notes
    }

    while ($true) {
        Show-Banner
        Write-Host '  [ OTIMIZAR - escolha o que aplicar ]' -ForegroundColor Cyan
        Write-Host ''
        foreach ($t in $tweaks) {
            if ($sel[[int]$t.Id]) { $mark = '[x]'; $col = 'White' } else { $mark = '[ ]'; $col = 'DarkGray' }
            Write-Host ('  {0} {1,2}  {2}' -f $mark, $t.Id, $t.Name) -ForegroundColor $col
            if ($t.Note) { Write-Host ('            ' + $t.Note) -ForegroundColor DarkGray }
        }
        if ($profNotes) {
            Write-Host ''
            Write-Host '  Perfil para este PC (escolhas automáticas):' -ForegroundColor Cyan
            foreach ($n in $profNotes) { Write-Host ('   - ' + $n) -ForegroundColor Gray }
        }
        Write-Host ''
        Write-Host '  Digite números para marcar/desmarcar (ex: 5 12)' -ForegroundColor Gray
        Write-Host '  P = perfil do meu PC | A = recomendados | T = todos | N = nenhum | Enter = APLICAR | V = voltar' -ForegroundColor Gray
        $in = (Read-Host '  >').Trim().ToUpper()

        if ($in -eq 'V') { return }
        if ($in -eq '')  { break }
        if ($in -eq 'P') {
            $prof = Get-AutoProfile
            foreach ($t in $tweaks) { $sel[[int]$t.Id] = [bool]$prof.Selected[[string]$t.Key] }
            $profNotes = $prof.Notes
            continue
        }
        if ($in -eq 'A') { foreach ($t in $tweaks) { $sel[[int]$t.Id] = [bool]$t.Default }; $profNotes = $null; continue }
        if ($in -eq 'T') { foreach ($t in $tweaks) { $sel[[int]$t.Id] = $true }; $profNotes = $null; continue }
        if ($in -eq 'N') { foreach ($t in $tweaks) { $sel[[int]$t.Id] = $false }; $profNotes = $null; continue }
        foreach ($tok in ($in -split '[,\s]+')) {
            if ($tok -match '^\d+$') {
                $n = [int]$tok
                if ($sel.ContainsKey($n)) { $sel[$n] = -not $sel[$n] }
            }
        }
    }

    $chosen = @($tweaks | Where-Object { $sel[[int]$_.Id] })
    if ($chosen.Count -eq 0) { Say '  Nada selecionado.' 'Yellow'; Wait-Enter; return }

    Show-Banner
    Say '  As otimizações alteram configurações do Windows. Cada valor alterado é salvo' 'Yellow'
    Say '  individualmente, então "Desfazer" restaura exatamente o estado anterior.' 'Yellow'
    Say ''
    if (-not (Confirm-YN 'Deseja continuar?' $false)) { return }

    $script:Errors = 0
    $m0 = Get-Metrics
    Say ''
    Say '  [ APLICANDO OTIMIZAÇÕES ]' 'Cyan'
    Say ''
    $i = 0
    foreach ($t in $chosen) {
        $i++
        Say ('  [{0,2}/{1}] {2}' -f $i, $chosen.Count, $t.Name) 'White'
        $before = $script:Errors
        $script:CurrentTweak = $t.Key
        try { & $t.Action } catch { Fail ($t.Name + ': ' + $_.Exception.Message) } finally { $script:CurrentTweak = $null }
        if ($script:Errors -eq $before) { Say '          OK' 'Green' }
        else { Say ('          concluído com {0} erro(s); veja o log' -f ($script:Errors - $before)) 'Yellow' }
    }
    Save-State

    if (-not $script:DryRun) {
        $m1 = Get-Metrics
        if (-not $script:State.Baseline) { $script:State.Baseline = $m0; Save-State }
        Say ''
        Say '  [ ANTES x AGORA ]' 'Cyan'
        Show-MetricsComparison $m0 $m1
    }

    Say ''
    Say ' ============================================================' 'DarkCyan'
    if ($script:DryRun) {
        Say '  Simulação concluída: nada foi alterado.' 'Yellow'
    } else {
        if ($script:Errors -eq 0) { Say '  Otimizações concluídas sem erros!' 'Green' }
        else { Say ('  Otimizações concluídas com {0} erro(s). Detalhes em: {1}' -f $script:Errors, $LogFile) 'Yellow' }
        Say '  Use REINICIAR (não "Desligar") para aplicar tudo.' 'White'
        Say ('  Backup: {0}' -f $StateFile) 'Gray'
        Say '  Depois de reiniciar, use o menu [6] para comparar com o estado de antes.' 'Gray'
    }
    Say ' ============================================================' 'DarkCyan'
    if (-not $script:DryRun) {
        if (Confirm-YN 'Reiniciar agora?' $false) {
            shutdown.exe /r /t 5 /c 'Azart Tweaks: reiniciando para aplicar otimizações'
        }
    }
}

# ------------------------------------------------------------
#  Desfazer (por item ou tudo)
# ------------------------------------------------------------
function Get-EntryKey {
    # Cada valor salvo no backup carrega o codigo da otimizacao que o criou.
    # Backups sem esse campo (versoes de teste anteriores) caem no grupo 'legado'.
    param($Entry)
    $p = $Entry.PSObject.Properties['Tweak']
    if ($p -and $p.Value) { return [string]$p.Value }
    return 'legado'
}

function Get-OrAddGroup {
    param([hashtable]$Groups, [string]$Key)
    if (-not $Groups.ContainsKey($Key)) {
        $Groups[$Key] = [pscustomobject]@{ Key = $Key; Name = $Key; Reg = 0; Svc = 0; Tasks = 0; Power = $false; Restore = $false }
    }
    return $Groups[$Key]
}

function Get-BackupGroups {
    $s = $script:State
    $names = @{}
    $order = @{}
    foreach ($t in (Get-Tweaks)) { $names[$t.Key] = $t.Name; $order[$t.Key] = [int]$t.Id }
    $names['legado'] = 'Backup anterior ao controle por item (restaura tudo o que foi salvo naquela época)'
    $order['legado'] = 999

    $groups = @{}
    foreach ($r in $s.Registry) { $g = Get-OrAddGroup $groups (Get-EntryKey $r); $g.Reg++ }
    foreach ($v in $s.Services) { $g = Get-OrAddGroup $groups (Get-EntryKey $v); $g.Svc++ }
    foreach ($t in $s.Tasks)    { $g = Get-OrAddGroup $groups (Get-EntryKey $t); $g.Tasks++ }
    if ($s.PowerPlan.Original)          { $g = Get-OrAddGroup $groups 'power';   $g.Power = $true }
    if ($s.SystemRestore.EnabledByAzart) { $g = Get-OrAddGroup $groups 'restore'; $g.Restore = $true }

    foreach ($g in $groups.Values) {
        if ($names.ContainsKey($g.Key)) { $g.Name = $names[$g.Key] }
    }
    $sorted = @($groups.Values | Sort-Object { if ($order.ContainsKey($_.Key)) { $order[$_.Key] } else { 998 } })
    return $sorted
}

function Format-GroupDetail {
    param($G)
    $p = @()
    if ($G.Reg -gt 0)   { $p += ('{0} valor(es) de registro' -f $G.Reg) }
    if ($G.Svc -gt 0)   { $p += ('{0} serviço(s)' -f $G.Svc) }
    if ($G.Tasks -gt 0) { $p += ('{0} tarefa(s)' -f $G.Tasks) }
    if ($G.Power)       { $p += 'plano de energia' }
    if ($G.Restore)     { $p += 'Restauração do Sistema (ligada pelo Azart)' }
    return ($p -join ', ')
}

function Restore-Keys {
    param([string[]]$Keys)
    $s = $script:State
    $script:Errors = 0

    Say '  Restaurando registro...' 'Gray'
    foreach ($r in @($s.Registry | Where-Object { $Keys -contains (Get-EntryKey $_) })) {
        try {
            if ($r.Existed) { Write-RegRaw $r.Path $r.Name $r.Value $r.Kind; Write-Log ("restaurado $($r.Path)\$($r.Name)") }
            else { Remove-RegRaw $r.Path $r.Name; Write-Log ("removido $($r.Path)\$($r.Name) (não existia)") }
            $s.Registry.Remove($r)
        } catch { Fail ("Falha ao restaurar $($r.Path)\$($r.Name): " + $_.Exception.Message) }
    }

    Say '  Restaurando serviços...' 'Gray'
    foreach ($sv in @($s.Services | Where-Object { $Keys -contains (Get-EntryKey $_) })) {
        $out = sc.exe config $sv.Name start= $sv.Mode 2>&1
        if ($LASTEXITCODE -ne 0) { Fail ("Serviço $($sv.Name): " + (($out | Out-String).Trim())); continue }
        if ($sv.WasRunning -and $sv.Mode -ne 'disabled') { Start-Service -Name $sv.Name -ErrorAction SilentlyContinue }
        Write-Log ("serviço $($sv.Name) -> $($sv.Mode)")
        $s.Services.Remove($sv)
    }

    Say '  Restaurando tarefas agendadas...' 'Gray'
    foreach ($t in @($s.Tasks | Where-Object { $Keys -contains (Get-EntryKey $_) })) {
        $ok = $true
        if ($t.WasEnabled) {
            try { Enable-ScheduledTask -TaskPath $t.Path -TaskName $t.Name -ErrorAction Stop | Out-Null }
            catch { Fail ("Tarefa $($t.Path)$($t.Name): " + $_.Exception.Message); $ok = $false }
        }
        if ($ok) { $s.Tasks.Remove($t) }
    }

    if (($Keys -contains 'power') -and $s.PowerPlan.Original) {
        Say '  Restaurando plano de energia original...' 'Gray'
        $list = (powercfg /list | Out-String)
        if ($list -match [regex]::Escape($s.PowerPlan.Original)) { powercfg /setactive $s.PowerPlan.Original | Out-Null }
        else { powercfg /setactive $BalancedGuid | Out-Null; Say '    Plano original não existe mais; usando Equilibrado.' 'Yellow' }
        if ($s.PowerPlan.Azart -and ($s.PowerPlan.Azart -ne $s.PowerPlan.Original)) {
            powercfg /delete $s.PowerPlan.Azart | Out-Null
        }
        $s.PowerPlan.Original = $null
        $s.PowerPlan.Azart    = $null
    }

    if (($Keys -contains 'restore') -and $s.SystemRestore.EnabledByAzart) {
        Say '  A Restauração do Sistema foi ligada pelo Azart (estava desligada).' 'Gray'
        $clear = $true
        if (Confirm-YN 'Desligar de novo em C:? ATENÇÃO: isso apaga os pontos de restauração existentes.' $false) {
            try {
                Disable-ComputerRestore -Drive ($env:SystemDrive + '\') -ErrorAction Stop
                Say '    Restauração do Sistema desligada.' 'Gray'
            } catch { Fail ('Não foi possível desligar a Restauração do Sistema: ' + $_.Exception.Message); $clear = $false }
        } else {
            Say '    Mantida ligada.' 'Gray'
        }
        if ($clear) { $s.SystemRestore.EnabledByAzart = $false }
    }

    if (-not (Test-HasState)) {
        $arch = Join-Path $BK ('state-revertido-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        try { Move-Item -LiteralPath $StateFile -Destination $arch -Force } catch { }
        $script:State = New-State
    } else {
        Save-State
    }

    Say ''
    if ($script:Errors -eq 0) { Say '  Restaurado. Reinicie o PC para concluir.' 'Green' }
    else { Say ('  Restauração com {0} erro(s). Os itens com falha continuam no backup para nova tentativa. Log: {1}' -f $script:Errors, $LogFile) 'Yellow' }
}

function Invoke-Revert {
    Import-State
    if (-not (Test-HasState)) {
        Say '  Nenhum backup do Azart encontrado.' 'Yellow'
        if (Test-Path -LiteralPath $LegacyBK) {
            $regs = @(Get-ChildItem -LiteralPath $LegacyBK -Filter '*.reg' -ErrorAction SilentlyContinue)
            if ($regs.Count -gt 0) {
                Say ('  Encontrado backup de uma versão de teste antiga ({0} arquivos .reg) em {1}.' -f $regs.Count, $LegacyBK) 'Yellow'
                Say '  Ele restaura chaves inteiras (pode reverter também tema/mouse alterados depois).' 'Yellow'
                if (-not $script:DryRun -and (Confirm-YN 'Restaurar o backup antigo mesmo assim?' $false)) {
                    foreach ($f in $regs) {
                        & reg.exe import $f.FullName *> $null
                        if ($LASTEXITCODE -eq 0) { Say ('    restaurado: ' + $f.Name) 'Gray' } else { Fail ('falha ao importar ' + $f.Name) }
                    }
                    Say '  Valores que não existiam antes (ex.: HwSchMode) podem permanecer. Reinicie o PC.' 'Yellow'
                }
            }
        }
        return
    }

    $groups = @(Get-BackupGroups)
    $keys = $null
    while ($true) {
        Show-Banner
        Write-Host '  [ DESFAZER - escolha o que restaurar ]' -ForegroundColor Cyan
        Write-Host ('  Backup iniciado em {0}' -f $script:State.Created) -ForegroundColor DarkGray
        Write-Host ''
        $n = 0
        foreach ($g in $groups) {
            $n++
            Write-Host ('  {0,2}  {1}' -f $n, $g.Name) -ForegroundColor White
            Write-Host ('        ' + (Format-GroupDetail $g)) -ForegroundColor DarkGray
        }
        Write-Host ''
        Write-Host '  Digite os números a desfazer (ex: 2 9) | T = tudo | V = voltar' -ForegroundColor Gray
        $in = (Read-Host '  >').Trim().ToUpper()

        if ($in -eq 'V') { return }
        if ($in -eq 'T') { $keys = @($groups | ForEach-Object { $_.Key }); break }
        $picked = New-Object System.Collections.ArrayList
        foreach ($tok in ($in -split '[,\s]+')) {
            if ($tok -match '^\d+$') {
                $idx = [int]$tok
                if (($idx -ge 1) -and ($idx -le $groups.Count)) {
                    $k = $groups[$idx - 1].Key
                    if (-not $picked.Contains($k)) { [void]$picked.Add($k) }
                }
            }
        }
        if ($picked.Count -gt 0) { $keys = @($picked); break }
    }

    Show-Banner
    Say '  [ DESFAZENDO OTIMIZAÇÕES ]' 'Cyan'
    foreach ($g in @($groups | Where-Object { $keys -contains $_.Key })) {
        Say ('  - {0}: {1}' -f $g.Name, (Format-GroupDetail $g)) 'White'
    }
    if ($script:DryRun) { Say '    [simulação] restauraria os itens acima.' 'DarkYellow'; return }
    if (-not (Confirm-YN 'Restaurar agora?' $true)) { return }
    Restore-Keys $keys
}

# ============================================================
#  Programa principal
# ============================================================
Write-Log ("=== Azart Tweaks v$($script:Version) iniciado por $OriginalUser (admin: $env:USERNAME) ===")
Import-State

while ($true) {
    Show-Banner
    if ($OriginalUser -and ($OriginalUser -ne $env:USERNAME)) {
        Write-Host ('  ATENÇÃO: executando como "{0}", mas você abriu como "{1}".' -f $env:USERNAME, $OriginalUser) -ForegroundColor Yellow
        Write-Host '  Ajustes do usuário (mouse, Modo de Jogo...) valerão para a conta de administrador.' -ForegroundColor Yellow
        Write-Host ''
    }
    Write-Host '  [1] Verificar componentes do PC'
    Write-Host '  [2] OTIMIZAR (escolher itens)'
    Write-Host '  [A] OTIMIZAR AUTOMATICAMENTE (perfil do meu PC)'
    Write-Host '  [3] Fechar apps pesados em segundo plano'
    Write-Host '  [4] Desativar telemetria e serviços de diagnóstico'
    Write-Host '  [5] Programas de inicialização (somente leitura)'
    Write-Host '  [6] Medir agora (comparar com o antes)'
    Write-Host '  [7] Desfazer (por item ou tudo)'
    if ($script:DryRun) { Write-Host '  [8] Modo simulação: LIGADO' -ForegroundColor Yellow } else { Write-Host '  [8] Modo simulação: desligado' }
    Write-Host '  [9] Abrir arquivo de log'
    Write-Host '  [0] Sair'
    Write-Host ''
    $op = (Read-Host '  Escolha uma opção').Trim()

    switch ($op) {
        '1' {
            Show-Banner; Show-Scan; Write-Host ''
            Show-AutoProfile; Write-Host ''
            if (Confirm-YN 'Abrir a tela de otimização já com esse perfil (você revisa antes de aplicar)?' $true) {
                Invoke-Optimize -Auto; Write-Host ''
            }
            Wait-Enter
        }
        '2' {
            Invoke-Optimize; Write-Host ''; Wait-Enter
        }
        'A' {
            Invoke-Optimize -Auto; Write-Host ''; Wait-Enter
        }
        '3' {
            Show-Banner
            Say '  [ APPS EM SEGUNDO PLANO ]' 'Cyan'
            Say ''
            Say '  Processos que mais usam memória agora:' 'White'
            Get-Process | Where-Object { $_.WorkingSet64 -gt 100MB } | Sort-Object WorkingSet64 -Descending |
                Select-Object -First 12 | ForEach-Object {
                    Say ('    {0}{1} MB' -f $_.ProcessName.PadRight(30), [math]::Round($_.WorkingSet64 / 1MB)) 'Gray'
                }
            Say ''
            Say '  Apps comuns que podem ser fechados para liberar CPU/RAM:' 'White'
            $found = @(Get-HeavyApps)
            if ($found.Count -eq 0) { Say '    Nenhum encontrado.' 'Gray' }
            else {
                Show-AppGroups $found
                Say ''
                Say '  Steam, Discord, antivírus e processos do sistema não são fechados.' 'Gray'
                if (Confirm-YN 'Fechar esses apps agora? (salve seu trabalho antes)' $false) {
                    $script:Errors = 0
                    Invoke-SingleTweak 'closeapps'
                }
            }
            Write-Host ''; Wait-Enter
        }
        '4' {
            Show-Banner
            Say '  Os serviços de telemetria enviam dados à Microsoft e rodam em segundo plano.' 'White'
            Say '  O Log de Eventos e o Assistente de Compatibilidade NÃO são desativados.' 'White'
            Say ''
            if (Confirm-YN 'Desativar telemetria e serviços de diagnóstico?' $false) {
                $script:Errors = 0
                Invoke-SingleTweak 'telemetry'
                if ($script:Errors -eq 0 -and -not $script:DryRun) { Say '  Pronto. Reinicie o PC para concluir.' 'Green' }
                elseif ($script:Errors -gt 0) { Say ('  Concluído com {0} erro(s). Veja o log.' -f $script:Errors) 'Yellow' }
            }
            Write-Host ''; Wait-Enter
        }
        '5' {
            Show-Banner; Show-Startup; Write-Host ''; Wait-Enter
        }
        '6' {
            Show-Banner
            Say '  [ MEDIÇÃO ]' 'Cyan'
            Say ''
            $now  = Get-Metrics
            $base = $script:State.Baseline
            if ($base) {
                Show-MetricsComparison $base $now
            } else {
                Say '  Ainda não há medição "antes": ela é salva na primeira vez que você aplica otimizações.' 'Yellow'
                Say '  Medição atual:' 'White'
                Show-MetricsComparison $null $now
            }
            Write-Host ''; Wait-Enter
        }
        '7' {
            Show-Banner; Invoke-Revert; Write-Host ''; Wait-Enter
        }
        '8' {
            $script:DryRun = -not $script:DryRun
        }
        '9' {
            if (Test-Path -LiteralPath $LogFile) { Start-Process notepad.exe -ArgumentList ('"{0}"' -f $LogFile) }
            else { Say '  Ainda não há log.' 'Yellow'; Start-Sleep -Seconds 1 }
        }
        '0' { return }
        default { }
    }
}
