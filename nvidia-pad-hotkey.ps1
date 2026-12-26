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
    '启动时暂停'           = $true
    '截图方式'             = 'nvidia'
    '内置截图_程序名'      = ''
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
# 内置截图成功后的提示音
$script:shotSound     = Get-BoolCfg $cfg['内置截图提示音'] $true
$script:shotSoundFile = [string]$cfg['内置截图提示音_文件']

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

function Play-ShotSound {
    try {
        $file = $script:shotSoundFile
        if (-not $file) {
            $local = Join-Path $PSScriptRoot 'shutter.wav'
            if (Test-Path -LiteralPath $local) { $file = $local }
            else { $file = 'C:\Windows\Media\Windows Menu Command.wav' }
        }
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
        $script:shotSound     = Get-BoolCfg $c['内置截图提示音'] $true
        $script:shotSoundFile = [string]$c['内置截图提示音_文件']
        Write-Log ('配置已重新载入: 截图键 {0} / 录屏键 {1} / 截图方式 {2} / 截图间隔 {3}ms / 录屏间隔 {4}ms / 轮询 {5}ms' -f `
            (Format-Combo $bindings[0].Parts), (Format-Combo $bindings[1].Parts), `
            $script:shotMode, $bindings[0].Cooldown, $bindings[1].Cooldown, $timer.Interval)
    }
    catch {
        Write-Log ("重新载入配置失败（已保留原设置）: " + $_.Exception.Message)
    }
}

# ---------- 组合键勾选小窗 ----------
function Show-ComboDialog([string]$title, [int[]]$current) {
    $d = New-Object System.Windows.Forms.Form
    $d.Text = $title
    $d.StartPosition = 'CenterParent'
    $d.FormBorderStyle = 'FixedDialog'
    $d.MaximizeBox = $false
    $d.MinimizeBox = $false
    $d.TopMost = $true
    $d.ClientSize = New-Object System.Drawing.Size(430, 250)

    $boxes = @{}
    $i = 0
    foreach ($name in $script:ButtonOrder) {
        $cb = New-Object System.Windows.Forms.CheckBox
        $cb.Text = $name
        $cb.Location = New-Object System.Drawing.Point((18 + ($i % 4) * 100), (16 + [math]::Floor($i / 4) * 32))
        $cb.Size = New-Object System.Drawing.Size(92, 24)
        if ($current -contains $script:ButtonMap[$name]) { $cb.Checked = $true }
        $d.Controls.Add($cb)
        $boxes[$name] = $cb
        $i++
    }

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = '选 2–4 个键。建议选游戏里不会同时按到的组合，避免副作用。'
    $hint.Location = New-Object System.Drawing.Point(18, 156)
    $hint.Size = New-Object System.Drawing.Size(396, 22)
    $d.Controls.Add($hint)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = '确定'
    $ok.Location = New-Object System.Drawing.Point(232, 196)
    $ok.Size = New-Object System.Drawing.Size(80, 30)
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = '取消'
    $cancel.Location = New-Object System.Drawing.Point(324, 196)
    $cancel.Size = New-Object System.Drawing.Size(80, 30)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel

    $d.Controls.Add($ok)
    $d.Controls.Add($cancel)
    $d.AcceptButton = $ok
    $d.CancelButton = $cancel

    $result = $d.ShowDialog()
    $picked = @()
    foreach ($name in $script:ButtonOrder) {
        if ($boxes[$name].Checked) { $picked += $script:ButtonMap[$name] }
    }
    $d.Dispose()

    if ($result -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
    if ($picked.Count -lt 2 -or $picked.Count -gt 4) {
        [void][System.Windows.Forms.MessageBox]::Show('请选择 2–4 个按键。', '提示', 'OK', 'Warning')
        return $null
    }
    return $picked
}

# ---------- 图形化设置窗口 ----------
function Show-SettingsForm {
    $c = Read-HotkeyConfig

    $frm = New-Object System.Windows.Forms.Form
    $frm.Text = '截图/录屏热键 - 设置'
    $frm.StartPosition = 'CenterScreen'
    $frm.FormBorderStyle = 'FixedDialog'
    $frm.MaximizeBox = $false
    $frm.MinimizeBox = $false
    $frm.TopMost = $true

    $cmbMode = New-Object System.Windows.Forms.ComboBox
    $cmbMode.DropDownStyle = 'DropDownList'
    [void]$cmbMode.Items.Add('NVIDIA 截图 (Alt+F1)')
    [void]$cmbMode.Items.Add('内置抓屏 (不经过 NVIDIA)')
    if ([string]$c['截图方式'] -eq 'builtin') { $cmbMode.SelectedIndex = 1 } else { $cmbMode.SelectedIndex = 0 }

    $chkPause = New-Object System.Windows.Forms.CheckBox
    $chkPause.Text = ''
    $chkPause.Checked = [bool]$c['启动时暂停']

    $txtApp = New-Object System.Windows.Forms.TextBox
    $txtApp.Text = [string]$c['内置截图_程序名']

    $chkSound = New-Object System.Windows.Forms.CheckBox
    $chkSound.Text = ''
    $chkSound.Checked = Get-BoolCfg $c['内置截图提示音'] $true

    $txtSound = New-Object System.Windows.Forms.TextBox
    $txtSound.Text = [string]$c['内置截图提示音_文件']

    $shotNow = Parse-Combo ([string]$c['截图_组合键']) @(0x0100, 0x0200, 0x0080)
    $recNow  = Parse-Combo ([string]$c['录制_组合键']) @(0x0100, 0x0200, 0x0040)

    $btnShotCombo = New-Object System.Windows.Forms.Button
    $btnShotCombo.Text = Format-Combo $shotNow

    $btnRecCombo = New-Object System.Windows.Forms.Button
    $btnRecCombo.Text = Format-Combo $recNow

    function New-Num([int]$v, [int]$min, [int]$max, [int]$inc) {
        $n = New-Object System.Windows.Forms.NumericUpDown
        $n.Minimum = $min
        $n.Maximum = $max
        $n.Increment = $inc
        if ($v -lt $min) { $v = $min }
        if ($v -gt $max) { $v = $max }
        $n.Value = [decimal]$v
        return $n
    }

    $numShot    = New-Num (Get-IntCfg $c['截图_最小间隔毫秒']    $configDefaults['截图_最小间隔毫秒'])    0 60000 100
    $numMax     = New-Num (Get-IntCfg $c['截图_突发保护_张数']   $configDefaults['截图_突发保护_张数'])   1 50 1
    $numWin     = New-Num (Get-IntCfg $c['截图_突发保护_窗口秒'] $configDefaults['截图_突发保护_窗口秒']) 1 600 1
    $numPause   = New-Num (Get-IntCfg $c['截图_突发保护_静默秒'] $configDefaults['截图_突发保护_静默秒']) 0 600 1
    $numRec     = New-Num (Get-IntCfg $c['录屏_最小间隔毫秒']    $configDefaults['录屏_最小间隔毫秒'])    0 60000 100
    $numPoll    = New-Num (Get-IntCfg $c['轮询间隔毫秒']         $configDefaults['轮询间隔毫秒'])         5 200 5
    $numWindow  = New-Num (Get-IntCfg $c['组合键_判定窗口毫秒']  $configDefaults['组合键_判定窗口毫秒'])  200 10000 100

    $rows = @(
        @{ Text = '截图组合键（点右侧修改）'; Ctrl = $btnShotCombo },
        @{ Text = '录屏组合键（点右侧修改）'; Ctrl = $btnRecCombo },
        @{ Text = '截图方式';              Ctrl = $cmbMode },
        @{ Text = '内置截图子文件夹（留空自动）'; Ctrl = $txtApp },
        @{ Text = '内置截图成功提示音';    Ctrl = $chkSound },
        @{ Text = '提示音文件（留空默认）'; Ctrl = $txtSound },
        @{ Text = '启动时暂停（开机需手动启用）'; Ctrl = $chkPause },
        @{ Text = '截图最小间隔 (ms)';      Ctrl = $numShot },
        @{ Text = '连拍保护：最多张数';     Ctrl = $numMax },
        @{ Text = '连拍保护：统计窗口 (s)'; Ctrl = $numWin },
        @{ Text = '连拍保护：静默时长 (s)'; Ctrl = $numPause },
        @{ Text = '录屏最小间隔 (ms)';      Ctrl = $numRec },
        @{ Text = '按键轮询间隔 (ms)';      Ctrl = $numPoll },
        @{ Text = '组合键判定窗口 (ms)';    Ctrl = $numWindow }
    )

    $y = 18
    foreach ($r in $rows) {
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = $r.Text
        $lbl.Location = New-Object System.Drawing.Point(18, ($y + 5))
        $lbl.Size = New-Object System.Drawing.Size(240, 22)
        $r.Ctrl.Location = New-Object System.Drawing.Point(266, $y)
        $r.Ctrl.Size = New-Object System.Drawing.Size(180, 24)
        $frm.Controls.Add($lbl)
        $frm.Controls.Add($r.Ctrl)
        $y += 32
    }

    $btnReset = New-Object System.Windows.Forms.Button
    $btnReset.Text = '恢复默认'
    $btnReset.Location = New-Object System.Drawing.Point(18, ($y + 10))
    $btnReset.Size = New-Object System.Drawing.Size(100, 30)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = '取消'
    $btnCancel.Location = New-Object System.Drawing.Point(236, ($y + 10))
    $btnCancel.Size = New-Object System.Drawing.Size(90, 30)

    $btnSave = New-Object System.Windows.Forms.Button
    $btnSave.Text = '保存并生效'
    $btnSave.Location = New-Object System.Drawing.Point(336, ($y + 10))
    $btnSave.Size = New-Object System.Drawing.Size(110, 30)

    $frm.Controls.Add($btnReset)
    $frm.Controls.Add($btnCancel)
    $frm.Controls.Add($btnSave)
    $frm.AcceptButton = $btnSave
    $frm.CancelButton = $btnCancel
    $frm.ClientSize = New-Object System.Drawing.Size(470, ($y + 56))

    # 用 script 作用域变量，保证事件回调里能拿到控件
    $script:sfForm    = $frm
    $script:sfShotCombo    = $shotNow
    $script:sfRecCombo     = $recNow
    $script:sfShotComboBtn = $btnShotCombo
    $script:sfRecComboBtn  = $btnRecCombo
    $script:sfMode    = $cmbMode
    $script:sfApp     = $txtApp
    $script:sfSound   = $chkSound
    $script:sfSoundFile = $txtSound
    $script:sfPause   = $chkPause
    $script:sfShot    = $numShot
    $script:sfMax     = $numMax
    $script:sfWin     = $numWin
    $script:sfSilence = $numPause
    $script:sfRec     = $numRec
    $script:sfPoll    = $numPoll
    $script:sfWindow  = $numWindow

    $btnCancel.add_Click({ $script:sfForm.Close() })

    $btnShotCombo.add_Click({
        $r = Show-ComboDialog '设置「截图」组合键' $script:sfShotCombo
        if ($r) {
            $script:sfShotCombo = $r
            $script:sfShotComboBtn.Text = (Format-Combo $r)
        }
    })

    $btnRecCombo.add_Click({
        $r = Show-ComboDialog '设置「录屏」组合键' $script:sfRecCombo
        if ($r) {
            $script:sfRecCombo = $r
            $script:sfRecComboBtn.Text = (Format-Combo $r)
        }
    })

    $btnReset.add_Click({
        $script:sfShotCombo = @(0x0100, 0x0200, 0x0080)
        $script:sfRecCombo  = @(0x0100, 0x0200, 0x0040)
        $script:sfShotComboBtn.Text = (Format-Combo $script:sfShotCombo)
        $script:sfRecComboBtn.Text  = (Format-Combo $script:sfRecCombo)
        $script:sfMode.SelectedIndex = 0
        $script:sfPause.Checked = [bool]$configDefaults['启动时暂停']
        $script:sfShot.Value    = [decimal]$configDefaults['截图_最小间隔毫秒']
        $script:sfMax.Value     = [decimal]$configDefaults['截图_突发保护_张数']
        $script:sfWin.Value     = [decimal]$configDefaults['截图_突发保护_窗口秒']
        $script:sfSilence.Value = [decimal]$configDefaults['截图_突发保护_静默秒']
        $script:sfSound.Checked = [bool]$configDefaults['内置截图提示音']
        $script:sfSoundFile.Text = ''
        $script:sfRec.Value     = [decimal]$configDefaults['录屏_最小间隔毫秒']
        $script:sfPoll.Value    = [decimal]$configDefaults['轮询间隔毫秒']
        $script:sfWindow.Value  = [decimal]$configDefaults['组合键_判定窗口毫秒']
    })

    $btnSave.add_Click({
        try {
            $mode = 'nvidia'
            if ($script:sfMode.SelectedIndex -eq 1) { $mode = 'builtin' }
            if (Test-ComboOverlap $script:sfShotCombo $script:sfRecCombo) {
                [void][System.Windows.Forms.MessageBox]::Show(
                    '两个组合键不能互相包含：否则按其中一个也会同时触发另一个。请改成完全不同的组合。',
                    '组合键冲突', 'OK', 'Warning')
                return
            }
            $new = [ordered]@{
                '说明'                 = '由设置界面生成。数值单位：毫秒 / 张 / 秒；截图方式：nvidia 或 builtin'
                '启动时暂停'           = [bool]$script:sfPause.Checked
                '截图方式'             = $mode
                '截图_组合键'           = (Format-Combo $script:sfShotCombo)
                '录制_组合键'           = (Format-Combo $script:sfRecCombo)
                '内置截图_程序名'      = [string]$script:sfApp.Text
                '内置截图提示音'       = [bool]$script:sfSound.Checked
                '内置截图提示音_文件'  = [string]$script:sfSoundFile.Text
                '截图_最小间隔毫秒'    = [int]$script:sfShot.Value
                '截图_突发保护_张数'   = [int]$script:sfMax.Value
                '截图_突发保护_窗口秒' = [int]$script:sfWin.Value
                '截图_突发保护_静默秒' = [int]$script:sfSilence.Value
                '录屏_最小间隔毫秒'    = [int]$script:sfRec.Value
                '轮询间隔毫秒'         = [int]$script:sfPoll.Value
                '组合键_判定窗口毫秒'  = [int]$script:sfWindow.Value
            }
            ($new | ConvertTo-Json -Depth 4) | Out-File -LiteralPath $configPath -Encoding UTF8
            '1' | Out-File -FilePath $reloadFile -Encoding ASCII -Force
            Reload-HotkeyConfig
            $script:sfForm.Close()
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show('保存失败：' + $_.Exception.Message, '错误', 'OK', 'Error')
        }
    })

    [void]$frm.ShowDialog()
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
