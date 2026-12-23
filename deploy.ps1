# CHCombatAlert 本地一键校验、安装与自动部署到 GitHub 脚本
# 用法：
#   .\deploy.ps1                        -> 同步本地魔兽目录 + 提交并推送到 GitHub main 分支
#   .\deploy.ps1 -Message "优化动画"    -> 自定义提交说明并推送
#   .\deploy.ps1 -ReleaseTag "v2.5.1"   -> 同步并打 Tag 推送，自动触发 GitHub Release 打包发布

param(
    [string]$Message = "chore: update CHCombatAlert",
    [string]$ReleaseTag = "",
    [string]$WowAddonsDir = "D:\zhanwang\World of Warcraft\_forever_\Interface\AddOns"
)

$ErrorActionPreference = "Stop"
$RepoDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $RepoDir

Write-Host "=== [1/3] 校验 Lua 语法与编码 ===" -ForegroundColor Cyan
$LuaparsePath = "E:/aiwow/tools/node_modules/luaparse"
if ((Get-Command node -ErrorAction SilentlyContinue) -and (Test-Path $LuaparsePath)) {
    node -e "
      const fs = require('fs');
      const luaparse = require('$LuaparsePath');
      for (const f of fs.readdirSync('.').filter(x => x.endsWith('.lua'))) {
        luaparse.parse(fs.readFileSync(f, 'utf8'), { luaVersion: '5.1' });
        console.log('  AST OK:', f);
      }
    "
    if ($LASTEXITCODE -ne 0) { throw "Lua 语法校验未通过，已中止部署！" }
} else {
    Write-Host "  (跳过 luaparse AST 检查，未检测到 E:/aiwow/tools/node_modules/luaparse)" -ForegroundColor DarkGray
}

Write-Host "=== [2/3] 同步安装到本地魔兽客户端 ===" -ForegroundColor Cyan
if (Test-Path $WowAddonsDir) {
    $TargetDir = Join-Path $WowAddonsDir "CHCombatAlert"
    if (-not (Test-Path $TargetDir)) { New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null }
    Copy-Item -Path "$RepoDir\CHCombatAlert.toc","$RepoDir\*.lua","$RepoDir\README.md","$RepoDir\CHANGELOG.md" -Destination $TargetDir -Force
    Write-Host "  已同步至: $TargetDir" -ForegroundColor Green
} else {
    Write-Host "  未找到客户端目录 $WowAddonsDir，跳过本地安装。" -ForegroundColor Yellow
}

Write-Host "=== [3/3] 自动提交并推送到 GitHub ===" -ForegroundColor Cyan
git add -A
$status = git status --porcelain
if ($status) {
    git commit -m $Message
} else {
    Write-Host "  工作区无新文件变更。" -ForegroundColor DarkGray
}

git push -u origin main

if ($ReleaseTag -ne "") {
    if ($ReleaseTag -notmatch '^v') { $ReleaseTag = "v$ReleaseTag" }
    Write-Host "  正在推送版本标签 $ReleaseTag 以触发 GitHub Release 自动打包..." -ForegroundColor Yellow
    git tag -f $ReleaseTag
    git push origin $ReleaseTag --force
}

Write-Host "=== 部署完成！GitHub 仓库: https://github.com/chenghaoorange/CHCombatAlert ===" -ForegroundColor Green
