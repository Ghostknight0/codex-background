# 在 Pester 临时目录中验证图标生成和应用升级后的回退，不改动真实快捷方式。
$root = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $root 'install-codex-background-shortcut.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($installer, [ref]$null, [ref]$null)
foreach ($name in 'Save-CodexIcon', 'Find-CodexIcon') {
    # 只加载图标函数，避免安装脚本写入用户配置。
    $node = $ast.Find({ param($item)
        $item -is [Management.Automation.Language.FunctionDefinitionAst] -and $item.Name -eq $name
    }, $true)
    . ([scriptblock]::Create($node.Extent.Text))
}

# 在模拟应用包之前判断本机是否具备集成测试条件。
$skipInstall = !(Get-AppxPackage OpenAI.Codex)
Describe '快捷方式图标' {
    It '应用包失效时保留缓存，首次安装没有资源时返回空值' {
        $original = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = Join-Path $TestDrive 'private-cache'
            Mock Get-AppxPackage { $null }
            Find-CodexIcon -LauncherDirectory $TestDrive | Should BeNullOrEmpty

            # 用固定字节模拟旧缓存，验证主程序缺失时不会覆盖原文件。
            $icon = Join-Path $TestDrive 'ChatGPT.ico'
            [IO.File]::WriteAllBytes($icon, [byte[]]@(1, 2, 3))
            $hash = (Get-FileHash $icon).Hash
            Mock Get-AppxPackage { [pscustomobject]@{ InstallLocation = $env:LOCALAPPDATA } }
            Mock Write-Warning {}
            Find-CodexIcon -LauncherDirectory $TestDrive | Should Be $icon
            (Get-FileHash $icon).Hash | Should Be $hash
            Mock Get-AppxPackage { $null }
            Find-CodexIcon -LauncherDirectory $TestDrive | Should Be $icon
        } finally { $env:LOCALAPPDATA = $original }
    }

    It '用本机应用包连续安装两次，快捷方式始终指向同一个多尺寸图标' -Skip:$skipInstall {
        # 在独立目录运行完整安装脚本，防止覆盖项目的 config.json 和桌面入口。
        $original = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = Join-Path $TestDrive 'private-cache'
            $copy = Join-Path $TestDrive 'install.ps1'
            Copy-Item -LiteralPath $installer -Destination $copy
            $link = Join-Path $TestDrive 'Background.lnk'
            $icon = Join-Path $TestDrive 'ChatGPT.ico'
            $shell = New-Object -ComObject WScript.Shell
            foreach ($run in 1, 2) {
                & pwsh.exe -NoProfile -File $copy -ShortcutPath $link -MediaDirectory $TestDrive `
                    -LauncherPath (Join-Path $root 'codex-background.ps1') `
                    -NativeLauncherSourcePath (Join-Path $root 'codex-background-launcher.cs') | Out-Null
                $LASTEXITCODE | Should Be 0
                $shell.CreateShortcut($link).IconLocation | Should Be "$icon,0"
                $bytes = [IO.File]::ReadAllBytes($icon)
                [BitConverter]::ToUInt16($bytes, 4) | Should BeGreaterThan 1
                # 检查可见像素，避免只校验路径却漏掉白底上完全隐形的图案。
                $sample = [Drawing.Icon]::new($icon, 32, 32)
                $bitmap = $sample.ToBitmap()
                try {
                    $dark = $light = 0
                    for ($y = 0; $y -lt 32; $y++) {
                        for ($x = 0; $x -lt 32; $x++) {
                            $pixel = $bitmap.GetPixel($x, $y)
                            if ($pixel.A -lt 128) { continue }
                            if ($pixel.GetBrightness() -lt 0.55) { $dark++ }
                            if ($pixel.GetBrightness() -gt 0.8) { $light++ }
                        }
                    }
                    $dark | Should BeGreaterThan 30
                    $light | Should BeGreaterThan 30
                } finally {
                    $bitmap.Dispose()
                    $sample.Dispose()
                }
                if ($run -eq 1) { $hash = (Get-FileHash $icon).Hash }
                (Get-FileHash $icon).Hash | Should Be $hash
            }
        } finally { $env:LOCALAPPDATA = $original }
    }
}
