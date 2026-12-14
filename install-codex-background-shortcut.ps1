# 安装无控制台背景快捷方式，并保存媒体与 Codex++ 启动配置。
[CmdletBinding()]
param(
    # 中文文件名会被本机桌面策略删除，因此默认使用稳定的英文入口名。
    [string]$ShortcutPath = (Join-Path ([Environment]::GetFolderPath("Desktop")) "Codex Background.lnk"),

    # 背景启动脚本默认与本安装脚本放在同一目录。
    [string]$LauncherPath = (Join-Path $PSScriptRoot "codex-background.ps1"),

    # 背景模式：image（固定单图）/ random（目录混合随机）/ video（目录随机视频）。
    [ValidateSet("image", "random", "video")]
    [string]$BackgroundMode = "random",

    # image 模式：固定图片路径；默认指向脚本同级 assets 示例图。
    [string]$ImagePath = (Join-Path $PSScriptRoot "assets\sample-background.jpg"),

    # random / video 模式：媒体目录（图片视频可混放）；默认指向脚本同级 assets。
    [string]$MediaDirectory = (Join-Path $PSScriptRoot "assets"),

    # 写入快捷方式的背景透明度（兜底默认值）；图片/视频可分别用下面两个参数覆盖。
    [ValidateRange(0.01, 1.0)]
    [double]$Opacity = 0.15,

    # 图片背景透明度；未指定（<=0）时回退到 $Opacity。
    [ValidateRange(0, 1.0)]
    [double]$ImageOpacity = 0,

    # 视频背景透明度；未指定（<=0）时回退到 $Opacity。默认 0.2。
    [ValidateRange(0, 1.0)]
    [double]$VideoOpacity = 0.2,

    # 运行时轮换间隔（秒），默认 60 分钟；0 = 不轮换。
    [ValidateRange(0, 86400)]
    [int]$RotateInterval = 3600,

    # Codex++ 主程序路径；留空（默认）时自动探测。
    # 本工具走 Codex++ launcher 启动 Codex（方案 C），因此依赖 Codex++ 已安装。
    [string]$CodexPlusLauncherPath = "",

    # 无控制台启动器源码和编译产物默认与安装脚本放在同一目录。
    [string]$NativeLauncherSourcePath = (Join-Path $PSScriptRoot "codex-background-launcher.cs"),

    [string]$NativeLauncherPath = (Join-Path $PSScriptRoot "codex-background-launcher.exe"),

    # 可手动指定 PowerShell；留空时优先选择 PowerShell 7。
    [string]$PowerShellPath = "",

    # 可手动指定 C# compiler；留空时使用系统 .NET Framework 64 位版本。
    [string]$CSharpCompilerPath = "",

    # 是否在快捷方式里写入 -SuppressCodexPlus 开关（持续压制 Codex++ 静态背景图）。
    # Codex++ 背景图默认应在 Codex++ 设置里关闭；此开关作保险，默认关闭。
    [switch]$SuppressCodexPlus
)

$ErrorActionPreference = "Stop"

function Find-CodexPlusLauncher {
    # 自动探测本机 Codex++ 主程序（codex-plus-plus.exe）路径。
    # 探测顺序：常见安装目录 → 注册表卸载项 → 桌面/开始菜单快捷方式。

    # 1. 常见安装目录。
    $commonCandidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Codex++\codex-plus-plus.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Codex++\Codex++.exe")
    )
    foreach ($candidate in $commonCandidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }

    # 2. 注册表卸载项（DisplayName 含 "Codex++"，反推 InstallLocation）。
    $regRoots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"
    )
    foreach ($root in $regRoots) {
        if (-not (Test-Path $root)) { continue }
        $entries = Get-ChildItem $root -ErrorAction SilentlyContinue | ForEach-Object {
            Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
        } | Where-Object { $_.DisplayName -match "Codex\+\+" }
        foreach ($entry in $entries) {
            foreach ($propName in @("InstallLocation", "DisplayIcon", "UninstallString")) {
                $val = $entry.$propName
                if (-not $val) { continue }
                $cleaned = $val.Trim('"').Trim()
                $dir = if (Test-Path $cleaned -PathType Container) { $cleaned }
                       elseif (Test-Path $cleaned -PathType Leaf) { Split-Path -Parent $cleaned }
                       else {
                           $firstToken = ($cleaned -split '\s+')[0].Trim('"')
                           if (Test-Path $firstToken -PathType Leaf) { Split-Path -Parent $firstToken }
                       }
                if ($dir) {
                    $candidate = Join-Path $dir "codex-plus-plus.exe"
                    if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                        return $candidate
                    }
                }
            }
        }
    }

    # 3. 桌面 / 开始菜单快捷方式（Codex++.lnk 读 TargetPath）。
    $lnkDirs = @(
        [Environment]::GetFolderPath("Desktop"),
        [Environment]::GetFolderPath("CommonDesktopDirectory"),
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"),
        (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs")
    )
    foreach ($dir in $lnkDirs) {
        if (-not (Test-Path $dir)) { continue }
        $lnks = Get-ChildItem $dir -Recurse -Filter "*.lnk" -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match "Codex\+\+" }
        foreach ($lnk in $lnks) {
            try {
                $sh = New-Object -ComObject WScript.Shell
                $target = $sh.CreateShortcut($lnk.FullName).TargetPath
                [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($sh)
                if ($target -and $target -match "codex-plus-plus\.exe$" -and (Test-Path -LiteralPath $target -PathType Leaf)) {
                    return $target
                }
            } catch {}
        }
    }

    return $null
}

# 将应用包内不同尺寸的 PNG 原样写入 ICO，保留图标透明度。
function Save-CodexIcon {
    param([string]$Assets, [string]$Destination)

    # 只选无底色的标准图标，避免同一尺寸混入浅色主题版本。
    $frames = @(Get-ChildItem -LiteralPath $Assets -File -Filter 'Square44x44Logo.targetsize-*_altform-unplated.png' |
        ForEach-Object {
            if ($_.Name -match 'targetsize-(\d+)_') {
                $size = [int]$Matches[1]
                if ($size -ge 1 -and $size -le 256) {
                    $bytes = [IO.File]::ReadAllBytes($_.FullName)
                    # 校验图片可以解码，避免损坏的资源替换旧缓存。
                    $stream = [IO.MemoryStream]::new($bytes)
                    try {
                        $image = [Drawing.Image]::FromStream($stream, $false, $true)
                        try {
                            if ($image.Width -eq $size -and $image.Height -eq $size) {
                                [pscustomobject]@{ Size = $size; Bytes = $bytes }
                            }
                        } finally { $image.Dispose() }
                    } finally { $stream.Dispose() }
                }
            }
        } | Sort-Object Size)
    if (!$frames.Count) { throw '应用包中没有可用的快捷方式图标' }

    # ICO 文件头占 6 字节，每张图片的索引占 16 字节，后面依次存放图片。
    $buffer = [IO.MemoryStream]::new()
    $writer = [IO.BinaryWriter]::new($buffer)
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$frames.Count)
        $offset = 6 + 16 * $frames.Count
        foreach ($frame in $frames) {
            # ICO 用 0 表示 256 像素，随后两字节为调色板数量和保留位。
            $side = [byte]($frame.Size % 256)
            $writer.Write([byte[]]@($side, $side, 0, 0))
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([int]$frame.Bytes.Length)
            $writer.Write([int]$offset)
            $offset += $frame.Bytes.Length
        }
        foreach ($frame in $frames) { $writer.Write($frame.Bytes) }
        # 写完再替换，避免安装中断时留下半个图标。
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Destination))
        $temp = "$Destination.$([guid]::NewGuid()).tmp"
        try {
            [IO.File]::WriteAllBytes($temp, $buffer.ToArray())
            [IO.File]::Move($temp, $Destination, $true)
        } finally { [IO.File]::Delete($temp) }
    } finally { $writer.Dispose() }
}

function Find-CodexIcon {
    # 仅在安装时刷新，快捷方式始终使用不含应用版本号的路径。
    $icon = Join-Path $env:LOCALAPPDATA 'CodexBackground\ChatGPT.ico'
    try {
        $pkg = Get-AppxPackage -Name OpenAI.Codex -ErrorAction Stop | Select-Object -First 1
        if ($pkg.InstallLocation) {
            Save-CodexIcon -Assets (Join-Path $pkg.InstallLocation 'assets') -Destination $icon
        }
    } catch {
        Write-Warning "无法更新 ChatGPT 图标，将沿用已有图标或启动器图标。$($_.Exception.Message)"
    }
    if (Test-Path -LiteralPath $icon -PathType Leaf) { return $icon }
    return $null
}

try {
    if (-not (Test-Path -LiteralPath $LauncherPath -PathType Leaf)) {
        throw "背景启动脚本不存在：$LauncherPath"
    }

    # 按模式校验资源：image 校验图片，random/video 校验媒体目录。
    $resolvedMediaPath = ""
    if ($BackgroundMode -eq "image") {
        if (-not (Test-Path -LiteralPath $ImagePath -PathType Leaf)) {
            throw "背景图片不存在：$ImagePath"
        }
        $resolvedMediaPath = (Resolve-Path -LiteralPath $ImagePath).Path
    }
    else {
        if ([string]::IsNullOrWhiteSpace($MediaDirectory)) {
            throw "$BackgroundMode 模式必须指定 -MediaDirectory 参数。"
        }
        if (-not (Test-Path -LiteralPath $MediaDirectory -PathType Container)) {
            throw "媒体目录不存在：$MediaDirectory"
        }
    }

    if (-not (Test-Path -LiteralPath $NativeLauncherSourcePath -PathType Leaf)) {
        throw "无控制台启动器源码不存在：$NativeLauncherSourcePath"
    }

    # Codex++ launcher 路径：未指定或不存在时自动探测。
    # Codex++ 是可选依赖：找不到则回退到 MSIX 自激活（仅背景功能，无增强）。
    $hasCodexPlus = $false
    if ([string]::IsNullOrWhiteSpace($CodexPlusLauncherPath) -or -not (Test-Path -LiteralPath $CodexPlusLauncherPath -PathType Leaf)) {
        if (-not [string]::IsNullOrWhiteSpace($CodexPlusLauncherPath)) {
            Write-Warning "指定的 Codex++ 主程序不存在，尝试自动探测：$CodexPlusLauncherPath"
        }
        $detected = Find-CodexPlusLauncher
        if ($detected) {
            $CodexPlusLauncherPath = $detected
            $hasCodexPlus = $true
            Write-Host "已自动探测到 Codex++：$CodexPlusLauncherPath"
        } else {
            Write-Host "未检测到 Codex++，快捷方式将直接激活 Codex（仅背景功能，无增强）。如需增强功能请安装 Codex++。"
        }
    }
    else {
        $hasCodexPlus = $true
    }

    if ([string]::IsNullOrWhiteSpace($PowerShellPath)) {
        $powerShellCommand = Get-Command "pwsh.exe" -ErrorAction SilentlyContinue
        if (-not $powerShellCommand) {
            $powerShellCommand = Get-Command "powershell.exe" -ErrorAction Stop
        }
        $PowerShellPath = $powerShellCommand.Source
    }

    if (-not (Test-Path -LiteralPath $PowerShellPath -PathType Leaf)) {
        throw "PowerShell 主程序不存在：$PowerShellPath"
    }

    if ([string]::IsNullOrWhiteSpace($CSharpCompilerPath)) {
        $compilerCandidates = @(
            (Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"),
            (Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe")
        )
        $CSharpCompilerPath = $compilerCandidates |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
            Select-Object -First 1
    }

    if (-not (Test-Path -LiteralPath $CSharpCompilerPath -PathType Leaf)) {
        throw "C# compiler 不存在：$CSharpCompilerPath"
    }

    $resolvedLauncherPath = (Resolve-Path -LiteralPath $LauncherPath).Path
    $resolvedMediaDirectory = if ($MediaDirectory) { (Resolve-Path -LiteralPath $MediaDirectory).Path } else { "" }
    $resolvedCodexPlusPath = if ($hasCodexPlus) { (Resolve-Path -LiteralPath $CodexPlusLauncherPath).Path } else { "" }
    $resolvedNativeLauncherSourcePath = (Resolve-Path -LiteralPath $NativeLauncherSourcePath).Path
    $resolvedPowerShellPath = (Resolve-Path -LiteralPath $PowerShellPath).Path
    $resolvedCSharpCompilerPath = (Resolve-Path -LiteralPath $CSharpCompilerPath).Path
    $resolvedNativeLauncherPath = [IO.Path]::GetFullPath($NativeLauncherPath)

    # ============================================================
    # 生成 config.json：把用户配置写入项目目录，快捷方式就不再需要携带参数。
    # （解决 .lnk 属性保存时参数被截断的问题）
    # 保存明确选择的 Codex++ 路径；留空时由核心脚本运行时探测。
    # ============================================================
    # image 模式 resolvedMediaPath 有值；random/video 模式为空，config 的 ImagePath 用入参原值。
    $configImagePath = if ($resolvedMediaPath) { $resolvedMediaPath } else { $ImagePath }
    $config = [ordered]@{
        BackgroundMode = $BackgroundMode
        MediaDirectory = $resolvedMediaDirectory
        ImagePath      = $configImagePath
        VideoPath      = $VideoPath
        RotateInterval = $RotateInterval
        Opacity        = $Opacity
        ImageOpacity   = $ImageOpacity
        VideoOpacity   = $VideoOpacity
        CodexPlusLauncherPath = $resolvedCodexPlusPath
        SuppressCodexPlus = [bool]$SuppressCodexPlus
    }
    $configPath = Join-Path $PSScriptRoot "config.json"
    $config | ConvertTo-Json | Set-Content -LiteralPath $configPath -Encoding UTF8
    Write-Host "已生成配置文件：$configPath"
    Write-Host "（改配置请编辑此文件，不要改快捷方式属性——会被 Windows 截断）"

    $nativeLauncherDirectory = Split-Path -Parent $resolvedNativeLauncherPath
    $shortcutDirectory = Split-Path -Parent $ShortcutPath

    if (-not (Test-Path -LiteralPath $nativeLauncherDirectory -PathType Container)) {
        # 用户可把编译产物放到自定义目录，安装时自动补齐目录。
        New-Item -ItemType Directory -Path $nativeLauncherDirectory -Force | Out-Null
    }

    $sourceWriteTime = (Get-Item -LiteralPath $resolvedNativeLauncherSourcePath).LastWriteTimeUtc
    $needsLauncherBuild = (
        -not (Test-Path -LiteralPath $resolvedNativeLauncherPath -PathType Leaf) -or
        (Get-Item -LiteralPath $resolvedNativeLauncherPath).LastWriteTimeUtc -lt $sourceWriteTime
    )

    if ($needsLauncherBuild) {
        # /target:winexe 让启动器自身没有控制台，再由它隐藏启动 PowerShell。
        Remove-Item -LiteralPath $resolvedNativeLauncherPath -Force -ErrorAction SilentlyContinue
        $compilerOutput = & $resolvedCSharpCompilerPath `
            "/nologo" `
            "/target:winexe" `
            "/optimize+" `
            "/out:$resolvedNativeLauncherPath" `
            $resolvedNativeLauncherSourcePath 2>&1

        if ($LASTEXITCODE -ne 0) {
            throw "无控制台启动器编译失败：$($compilerOutput -join [Environment]::NewLine)"
        }
    }

    if (-not (Test-Path -LiteralPath $resolvedNativeLauncherPath -PathType Leaf)) {
        throw "无控制台启动器构建失败：$resolvedNativeLauncherPath"
    }

    if (-not (Test-Path -LiteralPath $shortcutDirectory -PathType Container)) {
        # 支持测试目录或用户指定目录尚未创建的情况。
        New-Item -ItemType Directory -Path $shortcutDirectory -Force | Out-Null
    }

    # 快捷方式只指向 launcher.exe + pwsh + ps1，不传任何配置参数。
    # 所有配置已写入 config.json，核心脚本启动时读取。
    # 这样 Target+Args 极短（仅两个路径），手动改快捷方式属性→保存也不会截断。
    $fullArgs = "`"$resolvedPowerShellPath`" `"$resolvedLauncherPath`""

    # 探测 Codex 图标，取不到则用 launcher 自身图标。
    $codexIcon = Find-CodexIcon
    $iconLocation = if ($codexIcon) { "$codexIcon,0" } else { "$resolvedNativeLauncherPath,0" }

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($ShortcutPath)
    $shortcut.TargetPath = $resolvedNativeLauncherPath
    $shortcut.Arguments = $fullArgs
    $shortcut.WorkingDirectory = Split-Path -Parent $resolvedLauncherPath
    $shortcut.IconLocation = $iconLocation
    $shortcut.Description = "无控制台启动带可配置背景的 Codex（模式：$BackgroundMode）"
    # native launcher 是 Windows GUI 程序，普通窗口样式不会影响 Codex 窗口。
    $shortcut.WindowStyle = 1
    $shortcut.Save()

    # 主动释放 COM 对象，确保快捷方式在脚本退出前完成落盘。
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut)
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)

    Write-Host "已创建 Codex 背景版快捷方式：$ShortcutPath"
    if ($hasCodexPlus) {
        Write-Host "Codex++ 主程序：$resolvedCodexPlusPath（走 Codex++ 启动，含增强）"
    } else {
        Write-Host "启动方式：直接激活 Codex MSIX（无 Codex++，仅背景功能，无增强）"
    }
    Write-Host "背景模式：$BackgroundMode"
    if ($BackgroundMode -eq "image") {
        Write-Host "图片：$resolvedMediaPath"
    }
    else {
        Write-Host "媒体目录：$resolvedMediaDirectory"
    }
    # 计算实际生效的双透明度（与核心脚本一致：<=0 时回退到 $Opacity），用于日志显示。
    $effImg = if ($ImageOpacity -gt 0) { $ImageOpacity } else { $Opacity }
    $effVid = if ($VideoOpacity -gt 0) { $VideoOpacity } else { $Opacity }
    if ([Math]::Abs($effImg - $effVid) -lt 0.001) {
        Write-Host "透明度：$effImg（图片视频统一）"
    } else {
        Write-Host "透明度：图片 $effImg / 视频 $effVid"
    }
    Write-Host "轮换间隔：$(if ($RotateInterval -gt 0) { "$RotateInterval 秒" } else { "关闭" })"
    if ($SuppressCodexPlus) {
        Write-Host "Codex++ 背景压制：开启"
    }
    exit 0
}
catch {
    Write-Error $_.Exception.Message
    exit 1
}
