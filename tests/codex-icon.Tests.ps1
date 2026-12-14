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
            $env:LOCALAPPDATA = $TestDrive
            Mock Get-AppxPackage { $null }
            Find-CodexIcon | Should BeNullOrEmpty

            # 模拟应用包内的两种尺寸，覆盖 ICO 的 256 像素特殊编码。
            $assets = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'assets')
            foreach ($size in 16, 256) {
                $bitmap = [Drawing.Bitmap]::new($size, $size)
                try {
                    $path = Join-Path $assets.FullName "Square44x44Logo.targetsize-${size}_altform-unplated.png"
                    $bitmap.Save($path, [Drawing.Imaging.ImageFormat]::Png)
                } finally { $bitmap.Dispose() }
            }
            Mock Get-AppxPackage { [pscustomobject]@{ InstallLocation = $env:LOCALAPPDATA } }
            $icon = Find-CodexIcon
            $icon | Should Be (Join-Path $TestDrive 'CodexBackground\ChatGPT.ico')
            $bytes = [IO.File]::ReadAllBytes($icon)
            $bytes[4] | Should Be 2
            $bytes[6] | Should Be 16
            $bytes[22] | Should Be 0

            # 资源损坏或安装包暂不可用时，旧文件应保持完整。
            $hash = (Get-FileHash $icon).Hash
            [IO.File]::WriteAllBytes($path, [byte[]]@(0))
            Mock Write-Warning {}
            Find-CodexIcon | Should Be $icon
            (Get-FileHash $icon).Hash | Should Be $hash
            Mock Get-AppxPackage { $null }
            Find-CodexIcon | Should Be $icon
        } finally { $env:LOCALAPPDATA = $original }
    }

    It '用本机应用包连续安装两次，快捷方式始终指向同一个多尺寸图标' -Skip:$skipInstall {
        # 在独立目录运行完整安装脚本，防止覆盖项目的 config.json 和桌面入口。
        $original = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = $TestDrive
            $copy = Join-Path $TestDrive 'install.ps1'
            Copy-Item -LiteralPath $installer -Destination $copy
            $link = Join-Path $TestDrive 'Background.lnk'
            $icon = Join-Path $TestDrive 'CodexBackground\ChatGPT.ico'
            $shell = New-Object -ComObject WScript.Shell
            foreach ($run in 1, 2) {
                & pwsh.exe -NoProfile -File $copy -ShortcutPath $link -MediaDirectory $TestDrive `
                    -LauncherPath (Join-Path $root 'codex-background.ps1') `
                    -NativeLauncherSourcePath (Join-Path $root 'codex-background-launcher.cs') | Out-Null
                $LASTEXITCODE | Should Be 0
                $shell.CreateShortcut($link).IconLocation | Should Be "$icon,0"
                $bytes = [IO.File]::ReadAllBytes($icon)
                [BitConverter]::ToUInt16($bytes, 4) | Should BeGreaterThan 1
                if ($run -eq 1) { $hash = (Get-FileHash $icon).Hash }
                (Get-FileHash $icon).Hash | Should Be $hash
            }
        } finally { $env:LOCALAPPDATA = $original }
    }
}
