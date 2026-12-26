<#
  ============================================================================
  截图/录屏热键助手  (nvidia-pad-hotkey.ps1)
  ============================================================================

  【用途说明】
  本脚本仅用于把手柄背键转发成 NVIDIA 的「截图 / 录制」热键，方便玩家一键截图、
  一键开始/结束录屏。它不做任何与游戏玩法相关的事情：

    * 不修改游戏文件、不读写游戏内存
    * 不注入任何 DLL、不安装驱动、不 hook 游戏进程
    * 只做两件事：
        1) 用 Windows 公开 API (XInput) 读取手柄按键状态
        2) 向系统发送键盘事件 keybd_event(Alt+F1 / Alt+F9)，等同于你按键盘
    * 代码全部在下面，可逐行审阅，无隐藏逻辑、无网络通信

  对应关系（2026-12-10 实测）：
    左背键  LB+RB+RS  (XInput 0x0380)  ->  Alt+F1  NVIDIA 截图
    右背键  LB+RB+LS  (XInput 0x0340)  ->  Alt+F9  NVIDIA 录制开关

  【可改的参数都在同目录的 hotkey-config.json 里】
    第一次运行会自动生成。改完保存，右键托盘图标 -> 「重新载入配置」即可生效，
    不用重启脚本。参数说明见该文件内的「说明」字段。

  【托盘图标】
    * 绿色 = 运行中，灰色 = 已暂停
    * 左键单击图标 = 暂停 / 恢复
    * 右键菜单：暂停/恢复、重新载入配置、打开配置文件、隐藏图标、说明、退出
    * 默认「启动时暂停」，即开机自启后不会自动工作，需要你点一下图标才启用

  【用法】
    正常运行      : powershell -WindowStyle Hidden -ExecutionPolicy Bypass -File nvidia-pad-hotkey.ps1
    前台调试      : ... -Test
    详细诊断日志  : ... -Diag
    开机自启      : ... -Install
    取消开机自启  : ... -Uninstall
    强制启动即暂停: ... -StartPaused

  日志：%LOCALAPPDATA%\nvidia-pad-hotkey\hotkey.log
  ============================================================================
#>

param(
    [switch]$Test,
    [switch]$Install,
    [switch]$Uninstall,
    [switch]$Diag,
    [switch]$StartPaused,
    [switch]$ShowSettings,
    [switch]$ShotNow
)

$ErrorActionPreference = 'Stop'

# ---------- 开机自启 / 卸载（不受单实例限制） ----------
$startupDir = [Environment]::GetFolderPath('Startup')
$lnkPath    = Join-Path $startupDir 'NvidiaPadHotkey.lnk'

if ($Install) {
    $sh = New-Object -ComObject WScript.Shell
    $lnk = $sh.CreateShortcut($lnkPath)
    $lnk.TargetPath       = 'powershell.exe'
    $lnk.Arguments        = '-WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
    $lnk.WorkingDirectory = Split-Path $PSCommandPath
    $lnk.WindowStyle      = 7
    $lnk.Description      = '截图/录屏热键助手：手柄背键转发 NVIDIA 截图(Alt+F1)与录制(Alt+F9)，不修改游戏'
    $lnk.Save()
    Write-Host "已安装开机自启: $lnkPath"
    exit 0
}
if ($Uninstall) {
    if (Test-Path $lnkPath) { Remove-Item $lnkPath -Force; Write-Host "已移除开机自启: $lnkPath" }
    else { Write-Host '没有找到开机自启项' }
    exit 0
}

# ---------- 路径 / 单实例 ----------
$logDir  = Join-Path $env:LOCALAPPDATA 'nvidia-pad-hotkey'
$logFile = Join-Path $logDir 'hotkey.log'
$showFile   = Join-Path $logDir 'show.flag'
$reloadFile = Join-Path $logDir 'reload.flag'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Force -Path $logDir | Out-Null }

$configPath = Join-Path $PSScriptRoot 'hotkey-config.json'

$mutex = New-Object System.Threading.Mutex($false, 'Global\NvidiaPadHotkey')
if ($Install -or $Uninstall -or $ShowSettings -or $ShotNow) { $mutexAcquired = $true }
else { $mutexAcquired = $mutex.WaitOne(0) }
if (-not $mutexAcquired) {
    # 已有主实例在跑：让它显示图标并重新载入配置，然后本进程退出
    '1' | Out-File -FilePath $showFile   -Encoding ASCII -Force
    '1' | Out-File -FilePath $reloadFile -Encoding ASCII -Force
    Write-Host '已有实例在运行，已通知它显示托盘图标'
    exit 0
}

# ---------- 日志 ----------
function Write-Log([string]$msg) {
    if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt 2MB) {
        Move-Item -LiteralPath $logFile -Destination "$logFile.old" -Force
    }
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $msg
    Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
    if ($Test) { Write-Host $line }
}

# ---------- 配置 ----------
$configDefaults = [ordered]@{
    '说明'                 = '改完保存后，右键托盘图标 → 重新载入配置 即可生效，无需重启脚本。数值单位：毫秒 / 张 / 秒'
    '当前配置'             = '默认'
    '启动时暂停'           = $true
    '截图方式'             = 'nvidia'
    '内置截图_程序名'      = ''
    '截图提示音方案'       = 'shutter'
    '内置截图提示音'       = $true
    '内置截图提示音_文件'  = ''
    '截图_组合键'           = 'LB,RB,RS'
    '录制_组合键'           = 'LB,RB,LS'
    '截图_最小间隔毫秒'    = 3000
    '截图_突发保护_张数'   = 4
    '截图_突发保护_窗口秒' = 30
    '截图_突发保护_静默秒' = 10
    '录屏_最小间隔毫秒'    = 600
    '轮询间隔毫秒'         = 15
    '组合键_判定窗口毫秒'  = 1500
}

function Read-HotkeyConfig {
    if (-not (Test-Path $configPath)) {
        ($configDefaults | ConvertTo-Json -Depth 4) | Out-File -FilePath $configPath -Encoding UTF8
        Write-Log "已生成默认配置文件: $configPath"
        return $configDefaults
    }
    try {
        $raw = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $cfg = [ordered]@{}
        foreach ($k in $configDefaults.Keys) {
            $v = $raw.$k
            if ($null -ne $v) { $cfg[$k] = $v } else { $cfg[$k] = $configDefaults[$k] }
        }
        return $cfg
    }
    catch {
        Write-Log "配置文件解析失败，改用默认值: $($_.Exception.Message)"
        return $configDefaults
    }
}

$cfg = Read-HotkeyConfig
$script:activeProfile = [string]$cfg['当前配置']
if (-not $script:activeProfile) { $script:activeProfile = '默认' }

# 配置里的数字容错：写成 "600ms"、"６００"、留空、写成中文都不会让脚本崩，只会回退默认值
function Get-IntCfg($value, [int]$fallback) {
    $s = [string]$value
    $s = $s -replace '[^0-9]', ''
    if ($s.Length -gt 0) {
        $n = 0
        if ([int]::TryParse($s, [ref]$n) -and $n -gt 0) { return $n }
    }
    Write-Log ("配置项数值无效（{0}），已使用默认值 {1}" -f [string]$value, $fallback)
    return $fallback
}

$script:windowMs = Get-IntCfg $cfg['组合键_判定窗口毫秒'] $configDefaults['组合键_判定窗口毫秒']
$script:pollMs   = Get-IntCfg $cfg['轮询间隔毫秒']      $configDefaults['轮询间隔毫秒']

# 布尔配置容错（写成 "false"/0/否 都认）
function Get-BoolCfg($value, [bool]$fallback) {
    if ($null -eq $value) { return $fallback }
    if ($value -is [bool]) { return $value }
    $s = ([string]$value).Trim().ToLower()
    if ($s -in @('true','1','yes','是','开','on'))  { return $true }
    if ($s -in @('false','0','no','否','关','off')) { return $false }
    return $fallback
}

# ---------- 组合键：按键名 ↔ XInput 掩码 ----------
$script:ButtonOrder = @('A','B','X','Y','LB','RB','LS','RS','Start','Back','Up','Down','Left','Right')
$script:ButtonMap = @{
    'A' = 0x1000; 'B' = 0x2000; 'X' = 0x4000; 'Y' = 0x8000
    'LB' = 0x0100; 'RB' = 0x0200; 'LS' = 0x0040; 'RS' = 0x0080
    'Start' = 0x0010; 'Back' = 0x0020
    'Up' = 0x0001; 'Down' = 0x0002; 'Left' = 0x0004; 'Right' = 0x0008
}

function Parse-Combo([string]$text, [int[]]$fallback) {
    if (-not $text) { return $fallback }
    $masks = @()
    foreach ($tok in ($text -split '[,+;/\s]+')) {
        $t = $tok.Trim()
        if (-not $t) { continue }
        $hit = $script:ButtonOrder | Where-Object { $_ -ieq $t } | Select-Object -First 1
        if ($hit) { $masks += $script:ButtonMap[$hit] }
        else { Write-Log ("组合键里有未知按键「{0}」，已忽略" -f $t) }
    }
    $masks = @($masks | Sort-Object -Unique)
    if ($masks.Count -lt 2 -or $masks.Count -gt 4) {
        Write-Log ("组合键「{0}」无效（需要 2–4 个键），已用默认值 {1}" -f $text, (Format-Combo $fallback))
        return $fallback
    }
    return $masks
}

function Format-Combo([int[]]$masks) {
    $names = @()
    foreach ($n in $script:ButtonOrder) {
        if ($masks -contains $script:ButtonMap[$n]) { $names += $n }
    }
    if ($names.Count -eq 0) { return '(空)' }
    return ($names -join '+')
}

function Test-ComboOverlap([int[]]$a, [int[]]$b) {
    $onlyA = @($a | Where-Object { $b -notcontains $_ })
    $onlyB = @($b | Where-Object { $a -notcontains $_ })
    return (($onlyA.Count -eq 0) -or ($onlyB.Count -eq 0))
}

# 截图方式：nvidia = 注入 Alt+F1 交给 NVIDIA 存图；builtin = 脚本自己抓屏存图（绕开 NVIDIA）
$script:shotMode = [string]$cfg['截图方式']
if ($script:shotMode -ne 'builtin') { $script:shotMode = 'nvidia' }
# 内置截图用的子文件夹名；留空=自动识别前台程序
$script:shotAppName = [string]$cfg['内置截图_程序名']

# ---------- 截图提示音方案 ----------
# key -> 显示名 + 音频文件；文件不存在时该方案会在界面里被隐藏
$script:SoundPresets = [ordered]@{
    'shutter' = @{ Label = '快门 · 相机咔嚓（默认）'; File = (Join-Path $PSScriptRoot 'shutter.wav') }
    'notify'  = @{ Label = '通知 · Windows Notify';  File = 'C:\Windows\Media\Windows Notify.wav' }
    'generic' = @{ Label = '系统 · 通用提示';         File = 'C:\Windows\Media\Windows Notify System Generic.wav' }
    'ding'    = @{ Label = '叮 · 短促清亮';           File = 'C:\Windows\Media\ding.wav' }
    'menu'    = @{ Label = '轻点 · 菜单命令';         File = 'C:\Windows\Media\Windows Menu Command.wav' }
    'chimes'  = @{ Label = '风铃 · 轻柔';             File = 'C:\Windows\Media\chimes.wav' }
    'custom'  = @{ Label = '自定义 wav 文件';         File = '' }
    'off'     = @{ Label = '关闭音效';                File = '' }
}

function Get-SoundPresetKeys {
    # 只返回本机可用的方案（保留 off / custom）
    $keys = @()
    foreach ($k in $script:SoundPresets.Keys) {
        $f = $script:SoundPresets[$k].File
        if ($k -eq 'off' -or $k -eq 'custom' -or ($f -and (Test-Path -LiteralPath $f))) { $keys += $k }
    }
    return $keys
}

function Resolve-SoundPath([string]$scheme, [string]$customFile) {
    if (-not $scheme) { return $null }
    if ($scheme -eq 'off') { return $null }
    if ($scheme -eq 'custom') {
        if ($customFile -and (Test-Path -LiteralPath $customFile)) { return $customFile }
        $local = Join-Path $PSScriptRoot 'shutter.wav'
        if (Test-Path -LiteralPath $local) { return $local }
        return 'C:\Windows\Media\Windows Menu Command.wav'
    }
    if ($script:SoundPresets.Contains($scheme)) {
        $f = $script:SoundPresets[$scheme].File
        if ($f -and (Test-Path -LiteralPath $f)) { return $f }
    }
    # 未知方案 → 退回快门
    $local = Join-Path $PSScriptRoot 'shutter.wav'
    if (Test-Path -LiteralPath $local) { return $local }
    return $null
}

function Get-ConfigSoundScheme($c) {
    $scheme = [string]$c['截图提示音方案']
    if ($scheme -and $script:SoundPresets.Contains($scheme)) { return $scheme }
    # 兼容旧配置：没有「截图提示音方案」字段时，按旧的布尔 + 文件推断
    if (-not (Get-BoolCfg $c['内置截图提示音'] $true)) { return 'off' }
    if ([string]$c['内置截图提示音_文件']) { return 'custom' }
    return 'shutter'
}

# 内置截图成功后的提示音
$script:shotSoundScheme = Get-ConfigSoundScheme $cfg
$script:shotSoundFile   = Resolve-SoundPath $script:shotSoundScheme ([string]$cfg['内置截图提示音_文件'])
$script:shotSound       = [bool]$script:shotSoundFile

# ---------- XInput / 键盘注入 ----------
if (-not ('XInputPad' -as [type])) {
    Add-Type -Namespace Win32 -Name XInputPad -MemberDefinition @'
    [StructLayout(LayoutKind.Sequential)]
    public struct XINPUT_GAMEPAD {
        public ushort wButtons;
        public byte bLeftTrigger;
        public byte bRightTrigger;
        public short sThumbLX;
        public short sThumbLY;
        public short sThumbRX;
        public short sThumbRY;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct XINPUT_STATE {
        public uint dwPacketNumber;
        public XINPUT_GAMEPAD Gamepad;
    }
    [DllImport("xinput1_4.dll")] public static extern int XInputGetState(uint dwUserIndex, out XINPUT_STATE pState);
    [DllImport("user32.dll")]  public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

    const byte VK_MENU = 0x12;
    const uint KEYUP = 0x0002;

    public static void SendAltCombo(byte vk) {
        keybd_event(VK_MENU, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(40);
        keybd_event(vk, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(60);
        keybd_event(vk, 0, KEYUP, UIntPtr.Zero);
        System.Threading.Thread.Sleep(40);
        keybd_event(VK_MENU, 0, KEYUP, UIntPtr.Zero);
    }
'@
}

# ---------- 组合键定义（时间参数从配置读取） ----------
$VK_F1 = 0x70
$VK_F9 = 0x78

$shotParts = Parse-Combo ([string]$cfg['截图_组合键']) @(0x0100, 0x0200, 0x0080)
$recParts  = Parse-Combo ([string]$cfg['录制_组合键']) @(0x0100, 0x0200, 0x0040)
if (Test-ComboOverlap $shotParts $recParts) {
    Write-Log '两个组合键存在包含关系，其中一个会被另一个误触发，请到设置里改掉'
}

$bindings = @(
    [pscustomobject]@{
        Name       = ('截图 [{0}] -> Alt+F1' -f (Format-Combo $shotParts))
        Vk         = $VK_F1
        Parts      = $shotParts
        Cooldown   = Get-IntCfg $cfg['截图_最小间隔毫秒']    $configDefaults['截图_最小间隔毫秒']
        BurstMax   = Get-IntCfg $cfg['截图_突发保护_张数']   $configDefaults['截图_突发保护_张数']
        BurstWin   = Get-IntCfg $cfg['截图_突发保护_窗口秒'] $configDefaults['截图_突发保护_窗口秒']
        BurstPause = Get-IntCfg $cfg['截图_突发保护_静默秒'] $configDefaults['截图_突发保护_静默秒']
    },
    [pscustomobject]@{
        Name       = ('录屏 [{0}] -> Alt+F9' -f (Format-Combo $recParts))
        Vk         = $VK_F9
        Parts      = $recParts
        Cooldown   = Get-IntCfg $cfg['录屏_最小间隔毫秒']    $configDefaults['录屏_最小间隔毫秒']
        BurstMax   = 0
        BurstWin   = 0
        BurstPause = 0
    }
)

# ---------- 运行状态 ----------
$lastFire   = @{}
$latched    = @{}
$pending    = @{}
$pressAt    = @{}
$fireTimes  = @{}
$burstUntil = @{}
foreach ($b in $bindings) {
    $lastFire[$b.Name]   = [datetime]::MinValue
    $latched[$b.Name]    = $false
    $pending[$b.Name]    = $false
    $fireTimes[$b.Name]  = New-Object System.Collections.ArrayList
    $burstUntil[$b.Name] = [datetime]::MinValue
    foreach ($p in $b.Parts) { $pressAt["$($b.Name)|$p"] = $null }
}
$script:lastMask = @{}

$script:paused = Get-BoolCfg $cfg['启动时暂停'] $true
if ($StartPaused) { $script:paused = $true }

# ---------- 内置截图（不经过 NVIDIA，直接用 Windows 的 GDI 抓屏） ----------
if (-not ('Win32.FgWin' -as [type])) {
    Add-Type -Namespace Win32 -Name FgWin -MemberDefinition @'
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
'@
}

function Get-NvidiaCaptureBase {
    # 跟随 NVIDIA 的截图根目录（注册表里 DefaultPathW），读不到就用 E:\NVIDIA
    $base = 'E:\NVIDIA'
    try {
        $v = Get-ItemProperty 'HKCU:\SOFTWARE\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS' -ErrorAction Stop
        if ($v.DefaultPathW -is [byte[]]) {
            $s = ([System.Text.Encoding]::Unicode.GetString($v.DefaultPathW)).Trim([char]0)
            if ($s -and $s.Length -gt 2) { $base = $s }
        }
    }
    catch { }
    return $base
}

function Get-CaptureAppName {
    # 当前前台程序名，用来对应 NVIDIA 的 <游戏名> 子文件夹；桌面则用 Desktop
    try {
        $h = [Win32.FgWin]::GetForegroundWindow()
        if ($h -ne [IntPtr]::Zero) {
            $procId = 0
            [void][Win32.FgWin]::GetWindowThreadProcessId($h, [ref]$procId)
            if ($procId -gt 0) {
                $p = Get-Process -Id $procId -ErrorAction Stop
                if ($p.ProcessName -match '^(explorer|ApplicationFrameHost)$') { return 'Desktop' }
                $name = ''
                try { $name = $p.MainModule.FileVersionInfo.ProductName } catch { }
                if (-not $name) { try { $name = $p.MainModule.FileVersionInfo.FileDescription } catch { } }
                if (-not $name) { $name = $p.ProcessName }
                return $name
            }
        }
    }
    catch { }
    return 'Desktop'
}

function Play-SoundFile([string]$file) {
    try {
        if (-not $file) { return }
        if (Test-Path -LiteralPath $file) {
            $pl = New-Object System.Media.SoundPlayer $file
            $pl.Play()          # 异步播放，不阻塞
        }
        else {
            [System.Media.SystemSounds]::Asterisk.Play()
        }
    }
    catch { }
}

function Play-ShotSound {
    if (-not $script:shotSound) { return }
    Play-SoundFile $script:shotSoundFile
}

function Play-SoundPreview([string]$scheme, [string]$customFile) {
    if ($scheme -eq 'off') { return }
    $f = Resolve-SoundPath $scheme $customFile
    if ($f) { Play-SoundFile $f }
}

function Save-ScreenshotBuiltin {
    try {
        Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue

        $base  = Get-NvidiaCaptureBase
        $app   = ''
        if ($script:shotAppName) { $app = $script:shotAppName }
        if (-not $app) { $app = Get-CaptureAppName }

        # 去掉文件名里不能用的字符
        $app = ($app -replace '[\\/:*?"<>|]', ' ').Trim()
        if (-not $app) { $app = 'Desktop' }

        $dir = Join-Path $base $app
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }

        $vb  = [System.Windows.Forms.SystemInformation]::VirtualScreen
        $bmp = New-Object System.Drawing.Bitmap $vb.Width, $vb.Height
        $g   = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($vb.X, $vb.Y, 0, 0, (New-Object System.Drawing.Size $vb.Width, $vb.Height))
        $g.Dispose()

        # 文件名完全模仿 NVIDIA：<程序名> Screenshot yyyy.MM.dd - HH.mm.ss.ff.png
        $stamp = Get-Date -Format 'yyyy.MM.dd - HH.mm.ss.ff'
        $file  = Join-Path $dir ('{0} Screenshot {1}.png' -f $app, $stamp)
        $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        Write-Log ("内置截图已保存: {0}" -f $file)
        if ($script:shotSound) { Play-ShotSound }
    }
    catch {
        # 兜底：写不进去就退回 图片\Screenshots
        try {
            $dir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Screenshots'
            if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
            $file = Join-Path $dir ('Screenshot {0}.png' -f (Get-Date -Format 'yyyy.MM.dd - HH.mm.ss.ff'))
            $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            Write-Log ("内置截图已保存（回退到图片目录）: {0}" -f $file)
            if ($script:shotSound) { Play-ShotSound }
        }
        catch {
            Write-Log ("内置截图失败: " + $_.Exception.Message)
        }
    }
}

# ---------- 一次扫描 ----------
function Invoke-Scan {
    $state = New-Object Win32.XInputPad+XINPUT_STATE
    for ($i = 0; $i -lt 4; $i++) {
        $rc = [Win32.XInputPad]::XInputGetState([uint32]$i, [ref]$state)
        if ($rc -ne 0) { continue }
        $buttons = [int]$state.Gamepad.wButtons
        $now     = Get-Date

        if ($Diag) {
            if (-not $script:lastMask.ContainsKey($i) -or $script:lastMask[$i] -ne $buttons) {
                $script:lastMask[$i] = $buttons
                Write-Log ("[diag] 手柄#{0} 按键变化 -> 0x{1:X4}" -f $i, $buttons)
            }
        }

        foreach ($b in $bindings) {
            $newest  = [datetime]::MinValue
            $allSeen = $true

            foreach ($p in $b.Parts) {
                $key = "$($b.Name)|$p"
                if (($buttons -band $p) -ne 0 -and $null -eq $pressAt[$key]) { $pressAt[$key] = $now }
                if ($null -ne $pressAt[$key] -and ($now - $pressAt[$key]).TotalMilliseconds -gt $script:windowMs) {
                    $pressAt[$key] = $null
                }
                if ($null -eq $pressAt[$key]) { $allSeen = $false }
                elseif ($pressAt[$key] -gt $newest) { $newest = $pressAt[$key] }
            }

            $hit = ($allSeen -and (($now - $newest).TotalMilliseconds -le 250))

            if ($hit -and -not $latched[$b.Name]) {
                $pending[$b.Name] = $true
                $latched[$b.Name] = $true
                foreach ($p in $b.Parts) { $pressAt["$($b.Name)|$p"] = $null }
            }
            elseif (-not $hit) {
                $latched[$b.Name] = $false
            }

            if ($pending[$b.Name] -and (($now - $lastFire[$b.Name]).TotalMilliseconds -ge $b.Cooldown)) {
                $blocked = ($b.BurstMax -gt 0 -and $now -lt $burstUntil[$b.Name])
                if (-not $blocked -and -not $script:paused) {
                    if ($b.Vk -eq $VK_F1 -and $script:shotMode -eq 'builtin') {
                        Save-ScreenshotBuiltin
                        Write-Log ("触发 {0}（内置抓屏）  (手柄#{1}, buttons=0x{2:X4})" -f $b.Name, $i, $buttons)
                    }
                    else {
                        [Win32.XInputPad]::SendAltCombo([byte]$b.Vk)
                        Write-Log ("触发 {0}  (手柄#{1}, buttons=0x{2:X4})" -f $b.Name, $i, $buttons)
                    }
                    $lastFire[$b.Name] = $now

                    if ($b.BurstMax -gt 0) {
                        [void]$fireTimes[$b.Name].Add($now)
                        while ($fireTimes[$b.Name].Count -gt 0 -and
                               ($now - $fireTimes[$b.Name][0]).TotalSeconds -gt $b.BurstWin) {
                            $fireTimes[$b.Name].RemoveAt(0)
                        }
                        if ($fireTimes[$b.Name].Count -ge $b.BurstMax) {
                            $burstUntil[$b.Name] = $now.AddSeconds($b.BurstPause)
                            $fireTimes[$b.Name].Clear()
                            Write-Log ("截图过密，自动暂停 {0} 秒以防 NVIDIA 截图管线卡死" -f $b.BurstPause)
                        }
                    }
                }
                $pending[$b.Name] = $false
            }
        }
    }
}

# ---------- 托盘图标 ----------
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function New-RoundIcon([System.Drawing.Color]$color) {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $fill = New-Object System.Drawing.SolidBrush $color
    $g.FillEllipse($fill, 2, 2, 28, 28)
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), 3
    $g.DrawRectangle($pen, 9, 11, 14, 10)
    $g.DrawEllipse($pen, 14, 15, 4, 4)
    $g.Dispose()
    $h = $bmp.GetHicon()
    $ico = [System.Drawing.Icon]::FromHandle($h)
    $bmp.Dispose()
    return $ico
}
$iconOn  = New-RoundIcon ([System.Drawing.Color]::FromArgb(46, 160, 67))
$iconOff = New-RoundIcon ([System.Drawing.Color]::FromArgb(140, 140, 140))

$ni = New-Object System.Windows.Forms.NotifyIcon
$ni.Icon = $iconOn
$ni.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miTitle  = New-Object System.Windows.Forms.ToolStripMenuItem '截图/录屏热键助手'
$miTitle.Enabled = $false
$miState  = New-Object System.Windows.Forms.ToolStripMenuItem '状态：运行中'
$miState.Enabled = $false
$miToggle = New-Object System.Windows.Forms.ToolStripMenuItem '暂停热键'
$miSettings = New-Object System.Windows.Forms.ToolStripMenuItem '设置...'
$miSound  = New-Object System.Windows.Forms.ToolStripMenuItem '试听截图提示音'
$miReload = New-Object System.Windows.Forms.ToolStripMenuItem '重新载入配置'
$miOpen   = New-Object System.Windows.Forms.ToolStripMenuItem '打开配置文件'
$miHide   = New-Object System.Windows.Forms.ToolStripMenuItem '隐藏图标'
$miAbout  = New-Object System.Windows.Forms.ToolStripMenuItem '说明'
$miExit   = New-Object System.Windows.Forms.ToolStripMenuItem '退出'

[void]$menu.Items.Add($miTitle)
[void]$menu.Items.Add($miState)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miToggle)
[void]$menu.Items.Add($miSettings)
[void]$menu.Items.Add($miSound)
[void]$menu.Items.Add($miReload)
[void]$menu.Items.Add($miOpen)
[void]$menu.Items.Add($miHide)
[void]$menu.Items.Add($miAbout)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miExit)
$ni.ContextMenuStrip = $menu

function Update-Tray {
    if ($script:paused) {
        $ni.Icon = $iconOff
        $ni.Text = '截图/录屏热键：已暂停（点击启用）'
        $miState.Text  = '状态：已暂停'
        $miToggle.Text = '启用热键'
    }
    else {
        $ni.Icon = $iconOn
        $ni.Text = '截图/录屏热键：运行中（点击暂停）'
        $miState.Text  = '状态：运行中'
        $miToggle.Text = '暂停热键'
    }
}

function Set-Paused([bool]$value) {
    $script:paused = $value
    Update-Tray
    if ($value) { Write-Log '已暂停（不发送任何按键）' } else { Write-Log '已启用' }
}

function Reload-HotkeyConfig {
    try {
        $c = Read-HotkeyConfig
        $sp = Parse-Combo ([string]$c['截图_组合键']) @(0x0100, 0x0200, 0x0080)
        $rp = Parse-Combo ([string]$c['录制_组合键']) @(0x0100, 0x0200, 0x0040)
        if (Test-ComboOverlap $sp $rp) {
            Write-Log '两个组合键存在包含关系，其中一个会被另一个误触发，请改掉'
        }
        $bindings[0].Parts = $sp
        $bindings[1].Parts = $rp
        $bindings[0].Name  = ('截图 [{0}] -> Alt+F1' -f (Format-Combo $sp))
        $bindings[1].Name  = ('录屏 [{0}] -> Alt+F9' -f (Format-Combo $rp))

        # 组合键变了，旧的状态键作废，重建
        $pressAt.Clear(); $latched.Clear(); $pending.Clear()
        $lastFire.Clear(); $fireTimes.Clear(); $burstUntil.Clear()
        foreach ($b in $bindings) {
            $latched[$b.Name]    = $false
            $pending[$b.Name]    = $false
            $lastFire[$b.Name]   = [datetime]::MinValue
            $fireTimes[$b.Name]  = New-Object System.Collections.ArrayList
            $burstUntil[$b.Name] = [datetime]::MinValue
            foreach ($p in $b.Parts) { $pressAt["$($b.Name)|$p"] = $null }
        }

        $bindings[0].Cooldown   = Get-IntCfg $c['截图_最小间隔毫秒']    $configDefaults['截图_最小间隔毫秒']
        $bindings[0].BurstMax   = Get-IntCfg $c['截图_突发保护_张数']   $configDefaults['截图_突发保护_张数']
        $bindings[0].BurstWin   = Get-IntCfg $c['截图_突发保护_窗口秒'] $configDefaults['截图_突发保护_窗口秒']
        $bindings[0].BurstPause = Get-IntCfg $c['截图_突发保护_静默秒'] $configDefaults['截图_突发保护_静默秒']
        $bindings[1].Cooldown   = Get-IntCfg $c['录屏_最小间隔毫秒']    $configDefaults['录屏_最小间隔毫秒']
        $script:windowMs        = Get-IntCfg $c['组合键_判定窗口毫秒']  $configDefaults['组合键_判定窗口毫秒']
        $timer.Interval         = Get-IntCfg $c['轮询间隔毫秒']        $configDefaults['轮询间隔毫秒']
        $m = [string]$c['截图方式']
        if ($m -eq 'builtin' -or $m -eq 'nvidia') { $script:shotMode = $m }
        $script:shotAppName = [string]$c['内置截图_程序名']
        $script:shotSoundScheme = Get-ConfigSoundScheme $c
        $script:shotSoundFile   = Resolve-SoundPath $script:shotSoundScheme ([string]$c['内置截图提示音_文件'])
        $script:shotSound       = [bool]$script:shotSoundFile
        $script:activeProfile   = [string]$c['当前配置']
        if (-not $script:activeProfile) { $script:activeProfile = '默认' }
        Write-Log ('配置已重新载入: 方案「{9}」/ 截图键 {0} / 录屏键 {1} / 截图方式 {2} / 截图间隔 {3}ms / 录屏间隔 {4}ms / 轮询 {5}ms / 音效 {6}' -f `
            (Format-Combo $bindings[0].Parts), (Format-Combo $bindings[1].Parts), `
            $script:shotMode, $bindings[0].Cooldown, $bindings[1].Cooldown, $timer.Interval, $script:shotSoundScheme, '', '', $script:activeProfile)
    }
    catch {
        Write-Log ("重新载入配置失败（已保留原设置）: " + $_.Exception.Message)
    }
}

# ============================================================================
#  界面层：配色与控件工厂 / 配置方案（Profiles） / 提示音 / 设置窗口
# ============================================================================

# ---------- 配色 ----------
$script:Ui = @{
    Bg         = [System.Drawing.Color]::FromArgb(242, 244, 247)
    Card       = [System.Drawing.Color]::White
    Ink        = [System.Drawing.Color]::FromArgb(31, 35, 40)
    Muted      = [System.Drawing.Color]::FromArgb(107, 119, 133)
    Accent     = [System.Drawing.Color]::FromArgb(46, 160, 67)
    AccentDark = [System.Drawing.Color]::FromArgb(35, 134, 54)
    AccentSoft = [System.Drawing.Color]::FromArgb(232, 245, 236)
    Line       = [System.Drawing.Color]::FromArgb(221, 227, 234)
    Danger     = [System.Drawing.Color]::FromArgb(198, 40, 40)
    DangerSoft = [System.Drawing.Color]::FromArgb(253, 236, 236)
    HeaderBg   = [System.Drawing.Color]::FromArgb(31, 41, 55)
    HeaderSub  = [System.Drawing.Color]::FromArgb(154, 167, 180)
}
$script:UiFontName = 'Microsoft YaHei UI'

function New-UiFont([double]$size, [bool]$bold = $false) {
    $style = [System.Drawing.FontStyle]::Regular
    if ($bold) { $style = [System.Drawing.FontStyle]::Bold }
    return (New-Object System.Drawing.Font($script:UiFontName, $size, $style))
}

function New-UiLabel([string]$text, [int]$x, [int]$y, [int]$w, [int]$h, [double]$size = 9.5, [bool]$bold = $false, $color = $null) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text
    $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.Size = New-Object System.Drawing.Size($w, $h)
    $l.Font = New-UiFont $size $bold
    if ($null -eq $color) { $color = $script:Ui.Ink }
    $l.ForeColor = $color
    $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}

function New-UiButton([string]$text, [int]$w, [int]$h, [string]$kind = 'ghost') {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Width = $w
    $b.Height = $h
    $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $b.FlatAppearance.BorderSize = 0
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Font = New-UiFont 9.5 $true
    $b.TabStop = $false
    switch ($kind) {
        'primary' {
            $b.BackColor = $script:Ui.Accent
            $b.ForeColor = [System.Drawing.Color]::White
            $b.FlatAppearance.MouseOverBackColor = $script:Ui.AccentDark
            $b.FlatAppearance.MouseDownBackColor = $script:Ui.AccentDark
        }
        'soft' {
            $b.BackColor = $script:Ui.AccentSoft
            $b.ForeColor = $script:Ui.AccentDark
            $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(214, 238, 221)
            $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(198, 230, 207)
        }
        'danger' {
            $b.BackColor = $script:Ui.DangerSoft
            $b.ForeColor = $script:Ui.Danger
            $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(250, 220, 220)
            $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(246, 205, 205)
        }
        default {
            $b.BackColor = [System.Drawing.Color]::FromArgb(236, 240, 244)
            $b.ForeColor = $script:Ui.Ink
            $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(224, 230, 236)
            $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(212, 220, 228)
        }
    }
    return $b
}

function New-UiCard([int]$x, [int]$y, [int]$w, [int]$h) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point($x, $y)
    $p.Size = New-Object System.Drawing.Size($w, $h)
    $p.BackColor = $script:Ui.Card
    $p.add_Paint({
        param($s, $e)
        $pen = New-Object System.Drawing.Pen $script:Ui.Line, 1
        $e.Graphics.DrawRectangle($pen, 0, 0, ($s.Width - 1), ($s.Height - 1))
        $pen.Dispose()
    })
    return $p
}

function New-UiNum([int]$v, [int]$min, [int]$max, [int]$inc) {
    $n = New-Object System.Windows.Forms.NumericUpDown
    $n.Minimum = $min
    $n.Maximum = $max
    $n.Increment = $inc
    if ($v -lt $min) { $v = $min }
    if ($v -gt $max) { $v = $max }
    $n.Value = [decimal]$v
    $n.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $n.Font = New-UiFont 9.5
    $n.BackColor = [System.Drawing.Color]::White
    return $n
}

# ---------- 配置方案（Profiles） ----------
$script:ProfilesDir = Join-Path $PSScriptRoot 'profiles'

function Write-JsonFile([string]$path, $obj) {
    $dir = Split-Path -Path $path -Parent
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $json = $obj | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($path, $json, (New-Object System.Text.UTF8Encoding($true)))
}

function Get-ProfileFile([string]$name) { return (Join-Path $script:ProfilesDir ($name + '.json')) }

function Initialize-Profiles {
    if (-not (Test-Path -LiteralPath $script:ProfilesDir)) { New-Item -ItemType Directory -Force -Path $script:ProfilesDir | Out-Null }
    $def = Get-ProfileFile '默认'
    if (-not (Test-Path -LiteralPath $def)) {
        $live = Read-HotkeyConfig
        $copy = [ordered]@{}
        foreach ($k in $configDefaults.Keys) { $copy[$k] = $live[$k] }
        $copy['当前配置'] = '默认'
        Write-JsonFile $def $copy
    }
}

function Get-ProfileNames {
    Initialize-Profiles
    $names = @()
    if (Test-Path -LiteralPath $script:ProfilesDir) {
        $names = @(Get-ChildItem -LiteralPath $script:ProfilesDir -Filter '*.json' -File | ForEach-Object { $_.BaseName } | Sort-Object -Unique)
    }
    if ($names -notcontains '默认') { $names = @('默认') + $names }
    return $names
}

function Test-ProfileName([string]$name, [string]$except = '') {
    if (-not $name) { return '名称不能为空' }
    $name = $name.Trim()
    if ($name.Length -gt 20) { return '名称太长（最多 20 个字）' }
    if ($name -match '[\\/:*?"<>|]') { return '名称里不能包含  \ / : * ? " < > |' }
    if ($name -match '^\.+$') { return '名称不合法' }
    if ($name -eq '默认') { return '「默认」是内置保留名' }
    if ($name -ne $except) {
        foreach ($n in (Get-ProfileNames)) { if ($n -ieq $name) { return "已存在同名配置「$n」" } }
    }
    return $null
}

# 把配置对象（含全部字段）写到档案文件 + 作为当前生效的 live 配置
function Save-ConfigToProfile([string]$name, $cfgObj) {
    $copy = [ordered]@{}
    foreach ($k in $configDefaults.Keys) {
        if ($null -ne $cfgObj[$k]) { $copy[$k] = $cfgObj[$k] } else { $copy[$k] = $configDefaults[$k] }
    }
    $copy['当前配置'] = $name
    Write-JsonFile (Get-ProfileFile $name) $copy
    Write-JsonFile $configPath $copy
}

function Switch-ToProfile([string]$name) {
    $file = Get-ProfileFile $name
    if (-not (Test-Path -LiteralPath $file)) { Write-Log "配置方案不存在: $file"; return $false }
    try {
        $raw = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
        $c = [ordered]@{}
        foreach ($k in $configDefaults.Keys) {
            $v = $raw.$k
            if ($null -ne $v) { $c[$k] = $v } else { $c[$k] = $configDefaults[$k] }
        }
        $c['当前配置'] = $name
        Write-JsonFile $configPath $c
        Reload-HotkeyConfig
        Write-Log ("已切换到配置方案「{0}」" -f $name)
        return $true
    }
    catch {
        Write-Log ("切换配置方案失败: " + $_.Exception.Message)
        return $false
    }
}

# 启动时确保档案目录与「默认」存在
Initialize-Profiles

# ---------- 名称输入小窗 ----------
function Show-NameDialog([string]$title, [string]$prompt, [string]$initial, [string]$exceptName = '') {
    $d = New-Object System.Windows.Forms.Form
    $d.Text = $title
    $d.StartPosition = 'CenterParent'
    $d.FormBorderStyle = 'FixedDialog'
    $d.MaximizeBox = $false
    $d.MinimizeBox = $false
    $d.TopMost = $true
    $d.BackColor = $script:Ui.Bg
    $d.Font = New-UiFont 9.5
    $d.ClientSize = New-Object System.Drawing.Size(420, 196)

    $lbl = New-UiLabel $prompt 24 22 372 24 10 $true
    $d.Controls.Add($lbl)

    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Location = New-Object System.Drawing.Point(24, 54)
    $txt.Size = New-Object System.Drawing.Size(372, 30)
    $txt.Font = New-UiFont 11
    $txt.Text = $initial
    $txt.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $d.Controls.Add($txt)

    $err = New-UiLabel '' 24 90 372 20 8.5 $false $script:Ui.Danger
    $d.Controls.Add($err)

    $ok = New-UiButton '确定' 88 34 'primary'
    $ok.Location = New-Object System.Drawing.Point(220, 148)
    $d.Controls.Add($ok)

    $cancel = New-UiButton '取消' 88 34 'ghost'
    $cancel.Location = New-Object System.Drawing.Point(316, 148)
    $d.Controls.Add($cancel)

    $d.AcceptButton = $ok
    $d.CancelButton = $cancel

    $script:ndForm   = $d
    $script:ndTxt    = $txt
    $script:ndErr    = $err
    $script:ndExcept = $exceptName
    $script:ndResult = $null
    $script:ndClosing = $false

    $txt.add_TextChanged({ $script:ndErr.Text = '' })
    $ok.add_Click({
        $name = ([string]$script:ndTxt.Text).Trim()
        $bad = Test-ProfileName $name $script:ndExcept
        if ($bad) { $script:ndErr.Text = $bad; return }
        $script:ndResult = $name
        $script:ndClosing = $true
        $script:ndForm.Close()
    })
    $cancel.add_Click({
        $script:ndResult = $null
        $script:ndClosing = $true
        $script:ndForm.Close()
    })
    $d.add_FormClosing({
        param($s, $e)
        if (-not $script:ndClosing) { $script:ndResult = $null }
    })

    [void]$d.ShowDialog()
    $d.Dispose()
    return $script:ndResult
}

# ---------- 组合键图形化选择窗（手柄图） ----------
# 几何：坐标基于 560 x 340 的画布
$script:PadGeometry = @(
    @{ Name='LB';    Kind='rect';   X=112; Y=44;  W=104; H=30; R=14; Label='LB';    FontSize=10;   Font='Segoe UI' }
    @{ Name='RB';    Kind='rect';   X=344; Y=44;  W=104; H=30; R=14; Label='RB';    FontSize=10;   Font='Segoe UI' }
    @{ Name='Back';  Kind='rect';   X=242; Y=112; W=42;  H=20; R=9;  Label='Back';  FontSize=7;    Font='Segoe UI' }
    @{ Name='Start'; Kind='rect';   X=292; Y=112; W=42;  H=20; R=9;  Label='Start'; FontSize=7;    Font='Segoe UI' }
    @{ Name='LS';    Kind='circle'; X=248; Y=170; R=26;  Label='LS';   FontSize=8.5;  Font='Segoe UI' }
    @{ Name='RS';    Kind='circle'; X=336; Y=230; R=25;  Label='RS';   FontSize=8.5;  Font='Segoe UI' }
    @{ Name='Up';    Kind='rect';   X=141; Y=172; W=22;  H=26; R=5;  Label='▲';    FontSize=8;    Font='Segoe UI Symbol' }
    @{ Name='Down';  Kind='rect';   X=141; Y=208; W=22;  H=26; R=5;  Label='▼';    FontSize=8;    Font='Segoe UI Symbol' }
    @{ Name='Left';  Kind='rect';   X=121; Y=192; W=27;  H=22; R=5;  Label='◀';    FontSize=8;    Font='Segoe UI Symbol' }
    @{ Name='Right'; Kind='rect';   X=156; Y=192; W=27;  H=22; R=5;  Label='▶';    FontSize=8;    Font='Segoe UI Symbol' }
    @{ Name='Y';     Kind='circle'; X=413; Y=158; R=17;  Label='Y';    FontSize=10.5; Font='Segoe UI' }
    @{ Name='X';     Kind='circle'; X=377; Y=194; R=17;  Label='X';    FontSize=10.5; Font='Segoe UI' }
    @{ Name='B';     Kind='circle'; X=449; Y=194; R=17;  Label='B';    FontSize=10.5; Font='Segoe UI' }
    @{ Name='A';     Kind='circle'; X=413; Y=230; R=17;  Label='A';    FontSize=10.5; Font='Segoe UI' }
)

function Add-RoundRect($path, [float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    if ($r -gt ($w / 2)) { $r = $w / 2 }
    if ($r -gt ($h / 2)) { $r = $h / 2 }
    if ($r -le 0.1) { $path.AddRectangle((New-Object System.Drawing.RectangleF $x, $y, $w, $h)); return }
    $d = 2 * $r
    $path.AddArc($x, $y, $d, $d, 180, 90)
    $path.AddArc(($x + $w - $d), $y, $d, $d, 270, 90)
    $path.AddArc(($x + $w - $d), ($y + $h - $d), $d, $d, 0, 90)
    $path.AddArc($x, ($y + $h - $d), $d, $d, 90, 90)
    $path.CloseFigure()
}

function Draw-CenteredText($g, [string]$text, $font, $color, [float]$cx, [float]$cy) {
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $br = New-Object System.Drawing.SolidBrush $color
    $g.DrawString($text, $font, $br, $cx, $cy, $sf)
    $br.Dispose(); $sf.Dispose()
}

function Find-PadButtonAt([int]$x, [int]$y) {
    foreach ($btn in $script:PadGeometry) {
        if ($btn.Kind -eq 'circle') {
            $dx = $x - $btn.X; $dy = $y - $btn.Y
            if (($dx * $dx + $dy * $dy) -le (($btn.R + 2) * ($btn.R + 2))) { return $btn }
        }
        else {
            if ($x -ge ($btn.X - 2) -and $x -le ($btn.X + $btn.W + 2) -and $y -ge ($btn.Y - 2) -and $y -le ($btn.Y + $btn.H + 2)) { return $btn }
        }
    }
    return $null
}

function Draw-PadController($g, [int]$w, [int]$h, [int[]]$masks, [string]$hoverName) {
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.Clear([System.Drawing.Color]::White)

    $ink        = [System.Drawing.Color]::FromArgb(45, 55, 72)
    $accent     = [System.Drawing.Color]::FromArgb(46, 160, 67)
    $accentDark = [System.Drawing.Color]::FromArgb(35, 134, 54)
    $border     = [System.Drawing.Color]::FromArgb(188, 200, 213)
    $bodyFill   = [System.Drawing.Color]::FromArgb(236, 241, 246)
    $padBack    = [System.Drawing.Color]::FromArgb(219, 227, 236)

    # 柔和投影
    $shadow = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(18, 30, 41, 59))
    $sp = New-Object System.Drawing.Drawing2D.GraphicsPath
    $sp.FillMode = [System.Drawing.Drawing2D.FillMode]::Winding
    Add-RoundRect $sp 86 83 388 140 70
    $sp.AddEllipse(56, 145, 132, 180)
    $sp.AddEllipse(372, 145, 132, 180)
    $g.FillPath($shadow, $sp); $sp.Dispose(); $shadow.Dispose()

    # 手柄主体（圆角矩形 + 左右握把椭圆，Winding 合并为一个轮廓）
    $body = New-Object System.Drawing.Drawing2D.GraphicsPath
    $body.FillMode = [System.Drawing.Drawing2D.FillMode]::Winding
    Add-RoundRect $body 86 78 388 140 70
    $body.AddEllipse(56, 140, 132, 180)
    $body.AddEllipse(372, 140, 132, 180)
    $bf = New-Object System.Drawing.SolidBrush $bodyFill
    $g.FillPath($bf, $body); $bf.Dispose(); $body.Dispose()

    # 摇杆底座圆环
    $ringB = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(224, 231, 240))
    $g.FillEllipse($ringB, (248 - 34), (170 - 34), 68, 68)
    $g.FillEllipse($ringB, (336 - 33), (230 - 33), 66, 66)
    $ringB.Dispose()

    # D-pad 十字底座
    $pfb = New-Object System.Drawing.SolidBrush $padBack
    $dp = New-Object System.Drawing.Drawing2D.GraphicsPath
    Add-RoundRect $dp 121 192 62 22 6
    $g.FillPath($pfb, $dp); $dp.Dispose()
    $dp2 = New-Object System.Drawing.Drawing2D.GraphicsPath
    Add-RoundRect $dp2 141 172 22 62 6
    $g.FillPath($pfb, $dp2); $dp2.Dispose()
    $pfb.Dispose()

    # 各按键
    foreach ($btn in $script:PadGeometry) {
        $mask = $script:ButtonMap[$btn.Name]
        $selected = ($masks -contains $mask)
        $hover = ($hoverName -eq $btn.Name)
        $label = [string]$btn.Label

        if ($btn.Kind -eq 'circle') {
            $x = $btn.X - $btn.R; $y = $btn.Y - $btn.R; $d = 2 * $btn.R
            if ($selected) {
                $brush = New-Object System.Drawing.SolidBrush $accent
                $pen = New-Object System.Drawing.Pen $accentDark, 2.4
                $tcol = [System.Drawing.Color]::White
            } elseif ($hover) {
                $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(240, 250, 242))
                $pen = New-Object System.Drawing.Pen $accent, 2.4
                $tcol = $ink
            } else {
                $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
                $pen = New-Object System.Drawing.Pen $border, 1.6
                $tcol = $ink
            }
            $g.FillEllipse($brush, $x, $y, $d, $d)
            $g.DrawEllipse($pen, $x, $y, $d, $d)
            $brush.Dispose(); $pen.Dispose()
            $font = New-Object System.Drawing.Font($btn.Font, [float]$btn.FontSize, [System.Drawing.FontStyle]::Bold)
            Draw-CenteredText $g $label $font $tcol ([float]$btn.X) ([float]$btn.Y)
            $font.Dispose()
        }
        else {
            $path = New-Object System.Drawing.Drawing2D.GraphicsPath
            Add-RoundRect $path $btn.X $btn.Y $btn.W $btn.H $btn.R
            if ($selected) {
                $brush = New-Object System.Drawing.SolidBrush $accent
                $pen = New-Object System.Drawing.Pen $accentDark, 2.2
                $tcol = [System.Drawing.Color]::White
            } elseif ($hover) {
                $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(240, 250, 242))
                $pen = New-Object System.Drawing.Pen $accent, 2.2
                $tcol = $ink
            } else {
                $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
                $pen = New-Object System.Drawing.Pen $border, 1.6
                $tcol = $ink
            }
            $g.FillPath($brush, $path)
            $g.DrawPath($pen, $path)
            $brush.Dispose(); $pen.Dispose(); $path.Dispose()
            $font = New-Object System.Drawing.Font($btn.Font, [float]$btn.FontSize, [System.Drawing.FontStyle]::Bold)
            Draw-CenteredText $g $label $font $tcol ([float]($btn.X + $btn.W / 2)) ([float]($btn.Y + $btn.H / 2))
            $font.Dispose()
        }
    }
}

function Update-ComboDialogSummary {
    $n = $script:cdMasks.Count
    $names = (Format-Combo $script:cdMasks).Replace('+', ' + ')
    $script:cdTip.ForeColor = $script:Ui.Muted
    if ($n -eq 0) {
        $script:cdSummary.Text = '尚未选择按键'
        $script:cdTip.Text = '请在手柄图上点击至少 2 个按键'
    }
    else {
        $script:cdSummary.Text = ('已选 {0} 个：{1}' -f $n, $names)
        if ($n -lt 2) { $script:cdTip.Text = ('还需要再选 {0} 个按键' -f (2 - $n)) }
        elseif ($n -ge 4) { $script:cdTip.Text = '已达上限 4 个；点绿色按键可取消' }
        else { $script:cdTip.Text = '可以再添加，或点击绿色按键取消' }
    }
}

function Show-ComboDialog([string]$title, [int[]]$current) {
    $d = New-Object System.Windows.Forms.Form
    $d.Text = $title
    $d.StartPosition = 'CenterParent'
    $d.FormBorderStyle = 'FixedDialog'
    $d.MaximizeBox = $false
    $d.MinimizeBox = $false
    $d.TopMost = $true
    $d.BackColor = $script:Ui.Bg
    $d.Font = New-UiFont 9.5
    $d.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $d.ClientSize = New-Object System.Drawing.Size(720, 592)

    $d.Controls.Add((New-UiLabel '在手柄图上点击要组合的按键' 80 14 560 26 11.5 $true))
    $d.Controls.Add((New-UiLabel '绿色 = 已选；再点一次取消。一个组合需要 2–4 个按键。' 80 42 560 20 8.5 $false $script:Ui.Muted))

    $pad = New-Object System.Windows.Forms.Panel
    $pad.Location = New-Object System.Drawing.Point(80, 70)
    $pad.Size = New-Object System.Drawing.Size(560, 340)
    $pad.BackColor = [System.Drawing.Color]::White
    $pad.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pad.add_Paint({
        param($s, $e)
        Draw-PadController $e.Graphics $s.Width $s.Height $script:cdMasks $script:cdHover
    })
    $d.Controls.Add($pad)

    $summary = New-UiLabel '' 80 424 560 28 12.5 $true
    $d.Controls.Add($summary)
    $tip = New-UiLabel '' 80 458 560 22 8.5 $false $script:Ui.Muted
    $d.Controls.Add($tip)

    $ok = New-UiButton '确定' 100 36 'primary'
    $ok.Location = New-Object System.Drawing.Point(540, 534)
    $d.Controls.Add($ok)
    $cancel = New-UiButton '取消' 96 36 'ghost'
    $cancel.Location = New-Object System.Drawing.Point(432, 534)
    $d.Controls.Add($cancel)
    $d.AcceptButton = $ok
    $d.CancelButton = $cancel

    $script:cdForm = $d
    $script:cdPad = $pad
    $script:cdSummary = $summary
    $script:cdTip = $tip
    $script:cdMasks = @($current)
    $script:cdHover = ''
    $script:cdWant = $false
    $script:cdResult = @()

    Update-ComboDialogSummary

    $pad.add_MouseClick({
        param($s, $e)
        $hit = Find-PadButtonAt $e.X $e.Y
        if ($null -eq $hit) { return }
        $mask = $script:ButtonMap[$hit.Name]
        $list = New-Object System.Collections.ArrayList
        foreach ($m in $script:cdMasks) { [void]$list.Add($m) }
        if ($list.Contains($mask)) { $list.Remove($mask) }
        elseif ($list.Count -ge 4) {
            $script:cdTip.Text = '最多 4 个按键。点已选中的绿色按键可以取消。'
            $script:cdTip.ForeColor = $script:Ui.Danger
            return
        }
        else { [void]$list.Add($mask) }
        $script:cdMasks = @($list)
        Update-ComboDialogSummary
        $s.Invalidate()
    })

    $pad.add_MouseMove({
        param($s, $e)
        $hit = Find-PadButtonAt $e.X $e.Y
        $name = ''
        if ($hit) { $name = [string]$hit.Name }
        if ($name -ne $script:cdHover) {
            $script:cdHover = $name
            $s.Invalidate()
        }
    })
    $pad.add_MouseLeave({ $script:cdHover = ''; $script:cdPad.Invalidate() })

    $ok.add_Click({
        $n = $script:cdMasks.Count
        if ($n -lt 2 -or $n -gt 4) {
            $script:cdTip.ForeColor = $script:Ui.Danger
            if ($n -lt 2) { $script:cdTip.Text = ('还差 {0} 个按键：一个组合至少需要 2 个键。' -f (2 - $n)) }
            else { $script:cdTip.Text = '最多只能选 4 个按键。' }
            return
        }
        $script:cdResult = @($script:cdMasks)
        $script:cdWant = $true
        $script:cdForm.Close()
    })
    $cancel.add_Click({ $script:cdWant = $false; $script:cdForm.Close() })

    [void]$d.ShowDialog()
    $d.Dispose()
    if (-not $script:cdWant) { return $null }
    return $script:cdResult
}

# ---------- 设置窗体与控件之间的读写 ----------
function Get-FormConfig {
    $scheme = ''
    $i = $script:sfSound.SelectedIndex
    if ($i -ge 0 -and $i -lt $script:sfSoundKeys.Count) { $scheme = $script:sfSoundKeys[$i] }
    if (-not $scheme) { $scheme = 'shutter' }
    $mode = 'nvidia'
    if ($script:sfMode.SelectedIndex -eq 1) { $mode = 'builtin' }
    $new = [ordered]@{
        '说明'                 = '由设置界面生成。数值单位：毫秒 / 张 / 秒；截图方式：nvidia 或 builtin'
        '当前配置'             = $script:sfActive
        '启动时暂停'           = [bool]$script:sfPause.Checked
        '截图方式'             = $mode
        '截图_组合键'           = (Format-Combo $script:sfShotCombo)
        '录制_组合键'           = (Format-Combo $script:sfRecCombo)
        '内置截图_程序名'      = [string]$script:sfApp.Text
        '截图提示音方案'       = $scheme
        '内置截图提示音'       = ($scheme -ne 'off')
        '内置截图提示音_文件'  = [string]$script:sfSoundFile.Text
        '截图_最小间隔毫秒'    = [int]$script:sfShot.Value
        '截图_突发保护_张数'   = [int]$script:sfMax.Value
        '截图_突发保护_窗口秒' = [int]$script:sfWin.Value
        '截图_突发保护_静默秒' = [int]$script:sfSilence.Value
        '录屏_最小间隔毫秒'    = [int]$script:sfRec.Value
        '轮询间隔毫秒'         = [int]$script:sfPoll.Value
        '组合键_判定窗口毫秒'  = [int]$script:sfWindow.Value
    }
    return $new
}

function Set-FormFromConfig($c) {
    $script:sfSuppress = $true
    try {
        $scheme = Get-ConfigSoundScheme $c
        $sel = 0
        for ($i = 0; $i -lt $script:sfSoundKeys.Count; $i++) {
            if ($script:sfSoundKeys[$i] -eq $scheme) { $sel = $i }
        }
        $script:sfSound.SelectedIndex = $sel
        if ([string]$c['截图方式'] -eq 'builtin') { $script:sfMode.SelectedIndex = 1 } else { $script:sfMode.SelectedIndex = 0 }
        $script:sfShotCombo = Parse-Combo ([string]$c['截图_组合键']) @(0x0100, 0x0200, 0x0080)
        $script:sfRecCombo  = Parse-Combo ([string]$c['录制_组合键']) @(0x0100, 0x0200, 0x0040)
        $script:sfShotBtn.Text = Format-Combo $script:sfShotCombo
        $script:sfRecBtn.Text  = Format-Combo $script:sfRecCombo
        $script:sfApp.Text = [string]$c['内置截图_程序名']
        $script:sfSoundFile.Text = [string]$c['内置截图提示音_文件']
        $script:sfPause.Checked = [bool](Get-BoolCfg $c['启动时暂停'] $true)
        $script:sfShot.Value    = [decimal](Get-IntCfg $c['截图_最小间隔毫秒']    $configDefaults['截图_最小间隔毫秒'])
        $script:sfMax.Value     = [decimal](Get-IntCfg $c['截图_突发保护_张数']   $configDefaults['截图_突发保护_张数'])
        $script:sfWin.Value     = [decimal](Get-IntCfg $c['截图_突发保护_窗口秒'] $configDefaults['截图_突发保护_窗口秒'])
        $script:sfSilence.Value = [decimal](Get-IntCfg $c['截图_突发保护_静默秒'] $configDefaults['截图_突发保护_静默秒'])
        $script:sfRec.Value     = [decimal](Get-IntCfg $c['录屏_最小间隔毫秒']    $configDefaults['录屏_最小间隔毫秒'])
        $script:sfPoll.Value    = [decimal](Get-IntCfg $c['轮询间隔毫秒']         $configDefaults['轮询间隔毫秒'])
        $script:sfWindow.Value  = [decimal](Get-IntCfg $c['组合键_判定窗口毫秒']  $configDefaults['组合键_判定窗口毫秒'])
    }
    finally { $script:sfSuppress = $false }
    $script:sfBaseline = (Get-FormConfig | ConvertTo-Json -Compress)
}

function Refresh-ProfileList([string]$select = '') {
    $script:sfSuppress = $true
    try {
        $script:sfList.Items.Clear()
        foreach ($n in (Get-ProfileNames)) { [void]$script:sfList.Items.Add($n) }
        $want = $select
        if (-not $want) { $want = $script:sfActive }
        $found = $false
        for ($i = 0; $i -lt $script:sfList.Items.Count; $i++) {
            if ([string]$script:sfList.Items[$i] -eq $want) { $script:sfList.SelectedIndex = $i; $found = $true; break }
        }
        if (-not $found -and $script:sfList.Items.Count -gt 0) { $script:sfList.SelectedIndex = 0 }
    }
    finally { $script:sfSuppress = $false }
    if ($script:sfProfileBadge) { $script:sfProfileBadge.Text = '当前方案：' + $script:sfActive }
}

# ============================================================================
#  设置窗口
# ============================================================================
function Show-SettingsForm {
    Initialize-Profiles
    $c = Read-HotkeyConfig
    $active = [string]$c['当前配置']
    if (-not $active) { $active = '默认' }

    $frm = New-Object System.Windows.Forms.Form
    $frm.Text = '截图/录屏热键 · 设置'
    $frm.StartPosition = 'CenterScreen'
    $frm.FormBorderStyle = 'FixedDialog'
    $frm.MaximizeBox = $false
    $frm.MinimizeBox = $false
    $frm.TopMost = $true
    $frm.BackColor = $script:Ui.Bg
    $frm.Font = New-UiFont 9.5
    $frm.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $frm.ClientSize = New-Object System.Drawing.Size(900, 688)

    # ---------- 顶部标题栏 ----------
    $header = New-Object System.Windows.Forms.Panel
    $header.Location = New-Object System.Drawing.Point(0, 0)
    $header.Size = New-Object System.Drawing.Size(900, 66)
    $header.BackColor = $script:Ui.HeaderBg
    $frm.Controls.Add($header)

    $hTitle = New-UiLabel '截图 / 录屏热键' 24 9 320 30 15 $true ([System.Drawing.Color]::White)
    $hTitle.BackColor = $script:Ui.HeaderBg
    $header.Controls.Add($hTitle)
    $hSub = New-UiLabel '手柄背键  →  NVIDIA 截图 / 录屏开关' 24 38 360 22 9 $false $script:Ui.HeaderSub
    $hSub.BackColor = $script:Ui.HeaderBg
    $header.Controls.Add($hSub)

    $badge = New-UiLabel '当前方案：默认' 600 20 190 26 9.5 $true ([System.Drawing.Color]::FromArgb(167, 243, 198))
    $badge.TextAlign = 'MiddleRight'
    $badge.BackColor = $script:Ui.HeaderBg
    $header.Controls.Add($badge)

    $ver = New-UiLabel 'v1.1.1' 808 20 68 26 9 $false $script:Ui.HeaderSub
    $ver.TextAlign = 'MiddleRight'
    $ver.BackColor = $script:Ui.HeaderBg
    $header.Controls.Add($ver)

    # ---------- 左侧：配置方案 ----------
    $side = New-Object System.Windows.Forms.Panel
    $side.Location = New-Object System.Drawing.Point(16, 80)
    $side.Size = New-Object System.Drawing.Size(208, 502)
    $side.BackColor = $script:Ui.Card
    $side.add_Paint({
        param($s, $e)
        $pen = New-Object System.Drawing.Pen $script:Ui.Line, 1
        $e.Graphics.DrawRectangle($pen, 0, 0, ($s.Width - 1), ($s.Height - 1))
        $pen.Dispose()
    })
    $frm.Controls.Add($side)

    $side.Controls.Add((New-UiLabel '配置方案' 14 12 180 26 11 $true))
    $side.Controls.Add((New-UiLabel '一套组合键 + 音效 + 参数' 14 34 184 20 8 $false $script:Ui.Muted))

    $lst = New-Object System.Windows.Forms.ListBox
    $lst.Location = New-Object System.Drawing.Point(10, 60)
    $lst.Size = New-Object System.Drawing.Size(188, 336)
    $lst.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $lst.Font = New-UiFont 10.5
    $lst.BackColor = [System.Drawing.Color]::White
    $lst.ForeColor = $script:Ui.Ink
    $lst.ItemHeight = 30
    $lst.IntegralHeight = $false
    $lst.DrawMode = [System.Windows.Forms.DrawMode]::OwnerDrawFixed
    $lst.add_DrawItem({
        param($s, $e)
        if ($e.Index -lt 0) { return }
        $g = $e.Graphics
        $text = [string]$s.Items[$e.Index]
        $selected = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        if ($selected) {
            $br = New-Object System.Drawing.SolidBrush $script:Ui.Accent
            $g.FillRectangle($br, 2, ($e.Bounds.Top + 2), ($e.Bounds.Width - 4), ($e.Bounds.Height - 4))
            $br.Dispose()
            $tb = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
        }
        else {
            $tb = New-Object System.Drawing.SolidBrush $script:Ui.Ink
        }
        $f = New-Object System.Drawing.Font($script:UiFontName, 10.5, $(if ($selected) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }))
        $sf = New-Object System.Drawing.StringFormat
        $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
        $sf.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
        $sf.FormatFlags = [System.Drawing.StringFormatFlags]::NoWrap
        $g.DrawString($text, $f, $tb, (New-Object System.Drawing.RectangleF 8, $e.Bounds.Top, ($e.Bounds.Width - 12), $e.Bounds.Height), $sf)
        $f.Dispose(); $tb.Dispose(); $sf.Dispose()
    })
    $side.Controls.Add($lst)

    $btnNew = New-UiButton '＋ 新建配置' 188 36 'primary'
    $btnNew.Location = New-Object System.Drawing.Point(10, 404)
    $side.Controls.Add($btnNew)

    $btnRename = New-UiButton '重命名' 90 32 'ghost'
    $btnRename.Location = New-Object System.Drawing.Point(10, 446)
    $side.Controls.Add($btnRename)

    $btnDelete = New-UiButton '删除' 90 32 'danger'
    $btnDelete.Location = New-Object System.Drawing.Point(108, 446)
    $side.Controls.Add($btnDelete)

    $sideHint = New-UiLabel '点击列表即可切换，立即生效' 14 484 184 18 8 $false $script:Ui.Muted
    $side.Controls.Add($sideHint)

    # ---------- 右侧：卡片 A 按键映射 ----------
    $cardA = New-UiCard 244 80 640 132
    $frm.Controls.Add($cardA)
    $cardA.Controls.Add((New-UiLabel '按键映射' 18 10 200 24 11 $true))

    $cardA.Controls.Add((New-UiLabel '截图组合键' 18 46 150 24 9.5))
    $btnShotCombo = New-UiButton 'LB+RB+RS' 170 34 'soft'
    $btnShotCombo.Location = New-Object System.Drawing.Point(170, 40)
    $btnShotCombo.Font = New-UiFont 10.5 $true
    $cardA.Controls.Add($btnShotCombo)
    $cardA.Controls.Add((New-UiLabel '点此修改  ·  选游戏里不会同时按到的组合' 352 46 280 24 8.5 $false $script:Ui.Muted))

    $cardA.Controls.Add((New-UiLabel '录屏组合键' 18 88 150 24 9.5))
    $btnRecCombo = New-UiButton 'LB+RB+LS' 170 34 'soft'
    $btnRecCombo.Location = New-Object System.Drawing.Point(170, 82)
    $btnRecCombo.Font = New-UiFont 10.5 $true
    $cardA.Controls.Add($btnRecCombo)
    $cardA.Controls.Add((New-UiLabel '在北通里把背键宏录成同一组键，按下即触发' 352 88 280 24 8.5 $false $script:Ui.Muted))

    # ---------- 右侧：卡片 B 截图与音效 ----------
    $cardB = New-UiCard 244 224 640 208
    $frm.Controls.Add($cardB)
    $cardB.Controls.Add((New-UiLabel '截图与音效' 18 10 200 24 11 $true))

    $cardB.Controls.Add((New-UiLabel '截图方式' 18 48 150 24 9.5))
    $cmbMode = New-Object System.Windows.Forms.ComboBox
    $cmbMode.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbMode.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbMode.Font = New-UiFont 9.5
    $cmbMode.Size = New-Object System.Drawing.Size(250, 30)
    $cmbMode.Location = New-Object System.Drawing.Point(170, 42)
    [void]$cmbMode.Items.Add('NVIDIA 截图 (Alt+F1)')
    [void]$cmbMode.Items.Add('内置抓屏 · 推荐（不经过 NVIDIA）')
    $cardB.Controls.Add($cmbMode)

    $cardB.Controls.Add((New-UiLabel '提示音效' 18 88 150 24 9.5))
    $cmbSound = New-Object System.Windows.Forms.ComboBox
    $cmbSound.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbSound.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbSound.Font = New-UiFont 9.5
    $cmbSound.Size = New-Object System.Drawing.Size(250, 30)
    $cmbSound.Location = New-Object System.Drawing.Point(170, 82)
    $soundKeys = @()
    foreach ($k in (Get-SoundPresetKeys)) {
        [void]$cmbSound.Items.Add($script:SoundPresets[$k].Label)
        $soundKeys += $k
    }
    $cardB.Controls.Add($cmbSound)

    $btnPreview = New-UiButton '▷ 试听' 74 32 'ghost'
    $btnPreview.Location = New-Object System.Drawing.Point(432, 81)
    $cardB.Controls.Add($btnPreview)

    $cardB.Controls.Add((New-UiLabel '自定义音效文件' 18 128 150 24 9.5))
    $txtSound = New-Object System.Windows.Forms.TextBox
    $txtSound.Location = New-Object System.Drawing.Point(170, 122)
    $txtSound.Size = New-Object System.Drawing.Size(320, 30)
    $txtSound.Font = New-UiFont 9.5
    $txtSound.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $cardB.Controls.Add($txtSound)

    $btnBrowse = New-UiButton '浏览…' 64 32 'ghost'
    $btnBrowse.Location = New-Object System.Drawing.Point(498, 121)
    $cardB.Controls.Add($btnBrowse)

    $cardB.Controls.Add((New-UiLabel '截图子文件夹' 18 168 150 24 9.5))
    $txtApp = New-Object System.Windows.Forms.TextBox
    $txtApp.Location = New-Object System.Drawing.Point(170, 162)
    $txtApp.Size = New-Object System.Drawing.Size(250, 30)
    $txtApp.Font = New-UiFont 9.5
    $txtApp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $cardB.Controls.Add($txtApp)
    $cardB.Controls.Add((New-UiLabel '留空 = 自动识别前台程序名' 432 168 190 24 8.5 $false $script:Ui.Muted))

    # ---------- 右侧：卡片 C 时间与保护 ----------
    $cardC = New-UiCard 244 444 640 180
    $frm.Controls.Add($cardC)
    $cardC.Controls.Add((New-UiLabel '时间与保护' 18 10 200 24 11 $true))

    # 左列
    $cardC.Controls.Add((New-UiLabel '截图最小间隔 (ms)' 18 44 150 24 9))
    $numShot = New-UiNum (Get-IntCfg $c['截图_最小间隔毫秒'] $configDefaults['截图_最小间隔毫秒']) 0 60000 100
    $numShot.Location = New-Object System.Drawing.Point(170, 40); $numShot.Size = New-Object System.Drawing.Size(120, 28)
    $cardC.Controls.Add($numShot)

    $cardC.Controls.Add((New-UiLabel '按键轮询间隔 (ms)' 18 76 150 24 9))
    $numPoll = New-UiNum (Get-IntCfg $c['轮询间隔毫秒'] $configDefaults['轮询间隔毫秒']) 5 200 5
    $numPoll.Location = New-Object System.Drawing.Point(170, 72); $numPoll.Size = New-Object System.Drawing.Size(120, 28)
    $cardC.Controls.Add($numPoll)

    $cardC.Controls.Add((New-UiLabel '连拍保护 · 最多张数' 18 108 150 24 9))
    $numMax = New-UiNum (Get-IntCfg $c['截图_突发保护_张数'] $configDefaults['截图_突发保护_张数']) 1 50 1
    $numMax.Location = New-Object System.Drawing.Point(170, 104); $numMax.Size = New-Object System.Drawing.Size(120, 28)
    $cardC.Controls.Add($numMax)

    $cardC.Controls.Add((New-UiLabel '连拍保护 · 静默时长 (s)' 18 140 150 24 9))
    $numPause = New-UiNum (Get-IntCfg $c['截图_突发保护_静默秒'] $configDefaults['截图_突发保护_静默秒']) 0 600 1
    $numPause.Location = New-Object System.Drawing.Point(170, 136); $numPause.Size = New-Object System.Drawing.Size(120, 28)
    $cardC.Controls.Add($numPause)

    # 右列
    $cardC.Controls.Add((New-UiLabel '录屏最小间隔 (ms)' 330 44 150 24 9))
    $numRec = New-UiNum (Get-IntCfg $c['录屏_最小间隔毫秒'] $configDefaults['录屏_最小间隔毫秒']) 0 60000 100
    $numRec.Location = New-Object System.Drawing.Point(482, 40); $numRec.Size = New-Object System.Drawing.Size(120, 28)
    $cardC.Controls.Add($numRec)

    $cardC.Controls.Add((New-UiLabel '组合键判定窗口 (ms)' 330 76 150 24 9))
    $numWindow = New-UiNum (Get-IntCfg $c['组合键_判定窗口毫秒'] $configDefaults['组合键_判定窗口毫秒']) 200 10000 100
    $numWindow.Location = New-Object System.Drawing.Point(482, 72); $numWindow.Size = New-Object System.Drawing.Size(120, 28)
    $cardC.Controls.Add($numWindow)

    $cardC.Controls.Add((New-UiLabel '连拍保护 · 统计窗口 (s)' 330 108 150 24 9))
    $numWin = New-UiNum (Get-IntCfg $c['截图_突发保护_窗口秒'] $configDefaults['截图_突发保护_窗口秒']) 1 600 1
    $numWin.Location = New-Object System.Drawing.Point(482, 104); $numWin.Size = New-Object System.Drawing.Size(120, 28)
    $cardC.Controls.Add($numWin)

    $chkPause = New-Object System.Windows.Forms.CheckBox
    $chkPause.Text = '启动时暂停（开机后需手动启用）'
    $chkPause.AutoSize = $true
    $chkPause.Font = New-UiFont 9.5
    $chkPause.ForeColor = $script:Ui.Ink
    $chkPause.BackColor = [System.Drawing.Color]::White
    $chkPause.Location = New-Object System.Drawing.Point(330, 140)
    $cardC.Controls.Add($chkPause)

    # ---------- 底部按钮 ----------
    $btnReset = New-UiButton '恢复默认' 110 34 'ghost'
    $btnReset.Location = New-Object System.Drawing.Point(244, 638)
    $frm.Controls.Add($btnReset)

    $btnCancel = New-UiButton '取消' 104 34 'ghost'
    $btnCancel.Location = New-Object System.Drawing.Point(614, 638)
    $frm.Controls.Add($btnCancel)

    $btnSave = New-UiButton '保存并生效' 148 34 'primary'
    $btnSave.Location = New-Object System.Drawing.Point(736, 638)
    $frm.Controls.Add($btnSave)
    $frm.AcceptButton = $btnSave
    $frm.CancelButton = $btnCancel

    # ---------- 共享状态 ----------
    $script:sfForm        = $frm
    $script:sfActive      = $active
    $script:sfProfileBadge = $badge
    $script:sfSuppress    = $false
    $script:sfList        = $lst
    $script:sfShotCombo   = @(0x0100, 0x0200, 0x0080)
    $script:sfRecCombo    = @(0x0100, 0x0200, 0x0040)
    $script:sfShotBtn     = $btnShotCombo
    $script:sfRecBtn      = $btnRecCombo
    $script:sfMode        = $cmbMode
    $script:sfSound       = $cmbSound
    $script:sfSoundKeys   = $soundKeys
    $script:sfSoundFile   = $txtSound
    $script:sfApp         = $txtApp
    $script:sfPause       = $chkPause
    $script:sfShot        = $numShot
    $script:sfMax         = $numMax
    $script:sfWin         = $numWin
    $script:sfSilence     = $numPause
    $script:sfRec         = $numRec
    $script:sfPoll        = $numPoll
    $script:sfWindow      = $numWindow
    $script:sfBaseline    = ''

    Refresh-ProfileList $active
    Set-FormFromConfig $c

    # ---------- 事件 ----------
    $btnCancel.add_Click({ $script:sfForm.Close() })

    $btnShotCombo.add_Click({
        $r = Show-ComboDialog '设置「截图」组合键' $script:sfShotCombo
        if ($r) { $script:sfShotCombo = $r; $script:sfShotBtn.Text = (Format-Combo $r) }
    })

    $btnRecCombo.add_Click({
        $r = Show-ComboDialog '设置「录屏」组合键' $script:sfRecCombo
        if ($r) { $script:sfRecCombo = $r; $script:sfRecBtn.Text = (Format-Combo $r) }
    })

    $btnPreview.add_Click({
        $i = $script:sfSound.SelectedIndex
        $scheme = 'shutter'
        if ($i -ge 0 -and $i -lt $script:sfSoundKeys.Count) { $scheme = $script:sfSoundKeys[$i] }
        if ($scheme -eq 'off') { return }
        Play-SoundPreview $scheme ([string]$script:sfSoundFile.Text)
    })

    $btnBrowse.add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = 'WAV 音频 (*.wav)|*.wav|所有文件 (*.*)|*.*'
        $dlg.Title = '选择音效文件'
        if (Test-Path ([string]$script:sfSoundFile.Text)) { $dlg.InitialDirectory = Split-Path ([string]$script:sfSoundFile.Text) -Parent }
        $res = $dlg.ShowDialog()
        if ($res -eq [System.Windows.Forms.DialogResult]::OK) {
            $script:sfSoundFile.Text = $dlg.FileName
            for ($i = 0; $i -lt $script:sfSoundKeys.Count; $i++) {
                if ($script:sfSoundKeys[$i] -eq 'custom') { $script:sfSound.SelectedIndex = $i; break }
            }
        }
    })

    $btnReset.add_Click({
        $script:sfShotCombo = @(0x0100, 0x0200, 0x0080)
        $script:sfRecCombo  = @(0x0100, 0x0200, 0x0040)
        $script:sfShotBtn.Text = Format-Combo $script:sfShotCombo
        $script:sfRecBtn.Text  = Format-Combo $script:sfRecCombo
        $script:sfMode.SelectedIndex = 0
        $script:sfPause.Checked = [bool]$configDefaults['启动时暂停']
        $script:sfShot.Value    = [decimal]$configDefaults['截图_最小间隔毫秒']
        $script:sfMax.Value     = [decimal]$configDefaults['截图_突发保护_张数']
        $script:sfWin.Value     = [decimal]$configDefaults['截图_突发保护_窗口秒']
        $script:sfSilence.Value = [decimal]$configDefaults['截图_突发保护_静默秒']
        $script:sfRec.Value     = [decimal]$configDefaults['录屏_最小间隔毫秒']
        $script:sfPoll.Value    = [decimal]$configDefaults['轮询间隔毫秒']
        $script:sfWindow.Value  = [decimal]$configDefaults['组合键_判定窗口毫秒']
        $script:sfApp.Text = ''
        $script:sfSoundFile.Text = ''
        for ($i = 0; $i -lt $script:sfSoundKeys.Count; $i++) {
            if ($script:sfSoundKeys[$i] -eq 'shutter') { $script:sfSound.SelectedIndex = $i; break }
        }
    })

    # 切换方案（单击列表）
    $lst.add_SelectedIndexChanged({
        if ($script:sfSuppress) { return }
        if ($script:sfList.SelectedItem -eq $null) { return }
        $newName = [string]$script:sfList.SelectedItem
        if ($newName -eq $script:sfActive) { return }

        $dirty = ((Get-FormConfig | ConvertTo-Json -Compress) -ne $script:sfBaseline)
        if ($dirty) {
            $r = [System.Windows.Forms.MessageBox]::Show(
                ("当前方案「{0}」有未保存的修改。`n`n是：保存这些修改后再切换`n否：放弃修改并切换`n取消：留在当前方案" -f $script:sfActive),
                '切换配置方案', 'YesNoCancel', 'Question')
            if ($r -eq [System.Windows.Forms.DialogResult]::Cancel) { Refresh-ProfileList $script:sfActive; return }
            if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
                try {
                    $cc = Get-FormConfig
                    if (Test-ComboOverlap $script:sfShotCombo $script:sfRecCombo) {
                        [void][System.Windows.Forms.MessageBox]::Show('两个组合键不能互相包含，请先改好再切换。', '组合键冲突', 'OK', 'Warning')
                        Refresh-ProfileList $script:sfActive
                        return
                    }
                    Save-ConfigToProfile $script:sfActive $cc
                }
                catch {
                    [void][System.Windows.Forms.MessageBox]::Show('保存失败：' + $_.Exception.Message, '错误', 'OK', 'Error')
                    Refresh-ProfileList $script:sfActive
                    return
                }
            }
        }
        if (Switch-ToProfile $newName) {
            $script:sfActive = $newName
            Set-FormFromConfig (Read-HotkeyConfig)
            Refresh-ProfileList $newName
        }
        else {
            Refresh-ProfileList $script:sfActive
        }
    })

    # 新建配置
    $btnNew.add_Click({
        $suggest = '新配置'
        $i = 2
        while ((Get-ProfileNames) -contains $suggest) { $suggest = "新配置 $i"; $i++ }
        $name = Show-NameDialog '新建配置方案' '给这套配置起个名字（例如：游戏A）' $suggest
        if (-not $name) { return }
        try {
            if (Test-ComboOverlap $script:sfShotCombo $script:sfRecCombo) {
                [void][System.Windows.Forms.MessageBox]::Show('两个组合键不能互相包含，请先改好再新建。', '组合键冲突', 'OK', 'Warning')
                return
            }
            $cfgNew = Get-FormConfig
            $cfgNew['当前配置'] = $name
            Save-ConfigToProfile $name $cfgNew
            $script:sfActive = $name
            Reload-HotkeyConfig
            Set-FormFromConfig (Read-HotkeyConfig)
            Refresh-ProfileList $name
            Write-Log ("已新建配置方案「{0}」" -f $name)
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show('新建失败：' + $_.Exception.Message, '错误', 'OK', 'Error')
        }
    })

    # 重命名
    $btnRename.add_Click({
        if ($script:sfActive -eq '默认') {
            [void][System.Windows.Forms.MessageBox]::Show('内置的「默认」方案不能重命名。可以新建一个方案来用。', '重命名', 'OK', 'Information')
            return
        }
        $old = $script:sfActive
        $name = Show-NameDialog '重命名配置方案' '新的名称' $old $old
        if (-not $name -or $name -eq $old) { return }
        try {
            $oldFile = Get-ProfileFile $old
            $newFile = Get-ProfileFile $name
            Move-Item -LiteralPath $oldFile -Destination $newFile -Force
            $cfg = Get-FormConfig
            $cfg['当前配置'] = $name
            Write-JsonFile $newFile $cfg
            Write-JsonFile $configPath $cfg
            $script:sfActive = $name
            Reload-HotkeyConfig
            Set-FormFromConfig (Read-HotkeyConfig)
            Refresh-ProfileList $name
            Write-Log ("配置方案「{0}」已重命名为「{1}」" -f $old, $name)
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show('重命名失败：' + $_.Exception.Message, '错误', 'OK', 'Error')
        }
    })

    # 删除
    $btnDelete.add_Click({
        if ($script:sfActive -eq '默认') {
            [void][System.Windows.Forms.MessageBox]::Show('内置的「默认」方案不能删除。', '删除配置方案', 'OK', 'Information')
            return
        }
        $r = [System.Windows.Forms.MessageBox]::Show(
            ("确定删除配置方案「{0}」吗？`n此操作不可恢复。" -f $script:sfActive), '删除配置方案', 'YesNo', 'Warning')
        if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        try {
            $name = $script:sfActive
            Remove-Item -LiteralPath (Get-ProfileFile $name) -Force
            $script:sfActive = '默认'
            if (Switch-ToProfile '默认') {
                Set-FormFromConfig (Read-HotkeyConfig)
                Refresh-ProfileList '默认'
                Write-Log ("已删除配置方案「{0}」" -f $name)
            }
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show('删除失败：' + $_.Exception.Message, '错误', 'OK', 'Error')
        }
    })

    # 保存并生效
    $btnSave.add_Click({
        try {
            if (Test-ComboOverlap $script:sfShotCombo $script:sfRecCombo) {
                [void][System.Windows.Forms.MessageBox]::Show(
                    '两个组合键不能互相包含：否则按其中一个也会同时触发另一个。请改成完全不同的组合。',
                    '组合键冲突', 'OK', 'Warning')
                return
            }
            $cfgSave = Get-FormConfig
            Save-ConfigToProfile $script:sfActive $cfgSave
            Reload-HotkeyConfig
            $script:sfForm.Close()
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show('保存失败：' + $_.Exception.Message, '错误', 'OK', 'Error')
        }
    })

    # 启动时把焦点放在「保存并生效」，避免输入框默认获得焦点弹出输入法状态条
    try { $frm.ActiveControl = $btnSave } catch { }
    [void]$frm.ShowDialog()
    $frm.Dispose()
}


$miToggle.add_Click({ Set-Paused (-not $script:paused) })
$miSettings.add_Click({ Show-SettingsForm })
$miSound.add_Click({ Play-ShotSound })
$miReload.add_Click({ Reload-HotkeyConfig })
$miOpen.add_Click({ Start-Process notepad.exe -ArgumentList ('"{0}"' -f $configPath) })
$miHide.add_Click({
    $ni.Visible = $false
    Write-Log '托盘图标已隐藏（重新运行脚本可再次显示）'
})
$miAbout.add_Click({
    [void][System.Windows.Forms.MessageBox]::Show(
        "截图/录屏热键助手`n`n" +
        "用途：把手柄背键转发成 NVIDIA 的截图(Alt+F1) / 录制开关(Alt+F9)。`n" +
        "不修改游戏文件、不读写游戏内存、不注入 DLL、不安装驱动。`n`n" +
        ("截图组合键：" + (Format-Combo $bindings[0].Parts) + "`n") +
        ("录屏组合键：" + (Format-Combo $bindings[1].Parts) + "`n`n") +
        "组合键可在「设置」里勾选修改，也能直接编辑配置文件。`n" +
        "时间参数在 hotkey-config.json 里，右键菜单可重新载入。`n" +
        "点托盘图标可暂停/启用。",
        '说明', 'OK', 'Information')
})
$miExit.add_Click({
    $ni.Visible = $false
    $ni.Dispose()
    [System.Windows.Forms.Application]::Exit()
})
$ni.add_MouseClick({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Set-Paused (-not $script:paused) }
})

Update-Tray
Write-Log ('=== 启动 {0} | {1} ===' -f
    (($bindings | ForEach-Object { $_.Name }) -join ' ; '),
    $(if ($script:paused) { '默认暂停' } else { '运行中' }))

# ---------- 主循环 ----------
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $script:pollMs
$timer.add_Tick({
    try {
        if (Test-Path $showFile) {
            Remove-Item $showFile -Force -ErrorAction SilentlyContinue
            $ni.Visible = $true
            Write-Log '托盘图标已重新显示'
        }
        if (Test-Path $reloadFile) {
            Remove-Item $reloadFile -Force -ErrorAction SilentlyContinue
            Reload-HotkeyConfig
        }
        # 暂停时也照常读取手柄（只记录、不发送），方便排查问题
        Invoke-Scan
    }
    catch {
        Write-Log ("扫描异常（已忽略，程序继续运行）: " + $_.Exception.Message)
    }
})
$timer.Start()

# 直接打开设置窗口（配合快捷方式用）
if ($ShowSettings) {
    Show-SettingsForm
    $ni.Visible = $false
    $ni.Dispose()
    exit 0
}

# 立刻用内置方式截一张（自检用）
if ($ShotNow) {
    Save-ScreenshotBuiltin
    $ni.Visible = $false
    $ni.Dispose()
    exit 0
}

[System.Windows.Forms.Application]::Run()
