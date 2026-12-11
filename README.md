# WPS 队伍框 + 战斗助手（魔兽世界正式服插件）

适用客户端：魔兽世界正式服「至暗之夜」12.1.5 / 12.1.7（`## Interface: 120105, 120107`）。界面中文，繁体、简体客户端都能用。

本仓库有三个插件，三个都装：

| 文件夹 | 名字 | 作用 |
|---|---|---|
| `WPSParty` | WPS 队伍框 | 简洁的五人队伍框：点击施法、只显示你自己的增益和你能驱散的减益，点减益图标就驱散；每个队友右边一格常用技能 |
| `WPSCombatAssist` | WPS 战斗助手 | 大招／保命时机按钮、治疗专精的专注目标加血和驱散按钮、姓名板上缺哪个持续伤害、点一下驱散敌人增益 |
| `WPSSettings` | WPS 设置 | `/wps` 设置面板和小地图按钮（可选，但建议装） |

## 牧师三系适配（0.5.0 / 1.7.0）

| | 戒律 | 神圣 | 暗影 |
|---|---|---|---|
| 队伍框 左键 | 选中 | 选中 | 选中 |
| 右键 | 快速治療 | 快速治療 | 菜单 |
| 中键 | 真言術：盾 | 真言術：盾 | 真言術：盾 |
| Shift+左键 | 懺悟 | 聖言術：寧 | — |
| Shift+右键 | 驅淨術 | 驅淨術 | 驅淨疾病 |
| 队友右侧一格（死了改放復活術） | 痛苦鎮壓 | 守護聖靈 | 注入能量 |
| 队伍框里显示你的增益 | 盾、贖罪、癒合禱言、痛苦鎮壓、注入能量 | 盾、恢復、癒合禱言、守護聖靈、注入能量 | 盾、注入能量 |
| 驱散格显示的减益 | 魔法；点了「強化驅淨術」才显示疾病 | 同左 | 疾病 |
| 战斗助手 大招按钮 | 佈道 → 終極懺罪 → 注入能量 | 神化 → 神聖禮頌 | 虛無形態／黑暗異變 → 注入能量 |
| 保命按钮 | 絕望禱言 → 痛苦鎮壓 | 絕望禱言 → 守護聖靈 | 影散 → 絕望禱言 |
| 专注目标按钮 | 快速治療、盾、懺悟、驅淨術 | 快速治療、聖言術：寧、癒合禱言、驅淨術 | — |
| 姓名板缺持续伤害 | — | — | 吸血之觸；點了「喚來夢魘」再加暗言術：痛 |
| 驱散敌人增益一排 | 驅散魔法 | 驅散魔法 | 驅散魔法 |

技能都按学会没学会自动取舍，没学会的不绑定、不显示。技能编号已对照 wago.tools 的 12.1.7.71401 技能表核对过。牧师部分还没在游戏里实测，有问题请反馈。

---

## 给 AI agent 的安装说明

照下面做，不需要改任何代码或设置文件。

### 1. 找到插件目录 `Interface/AddOns`

插件目录在魔兽世界安装目录里的 `_retail_/Interface/AddOns/`。默认位置：

- **Mac**：`/Applications/World of Warcraft/_retail_/Interface/AddOns/`
- **Windows**：`C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns\`（也常见 `C:\Program Files\World of Warcraft\...` 或其它盘符，如 `D:\World of Warcraft\...`）

不在默认位置时：打开战网（Battle.net）→ 魔兽世界 → 齿轮「⚙」→「在资源管理器中显示 / 在 Finder 中显示」，进入 `_retail_` 文件夹。
`AddOns` 文件夹不存在就新建（`Interface` 也一样）。注意是 `_retail_`（正式服），不是 `_classic_` 或 `_ptr_`。

### 2. 下载并复制三个文件夹

这是**私有仓库**。先确认：仓库主人已经把你的 GitHub 账号加为协作者，并且你已在 https://github.com/notifications 或邮件里接受邀请。
然后在这台电脑上用你自己的账号登录 GitHub 命令行（装 gh：Mac `brew install gh`，Windows `winget install GitHub.cli`）：

```bash
gh auth login
```

登录后用 `gh repo clone` 下载（下面命令里的 `git clone` 也可以换成 `gh repo clone rickexpgame/wps-addons`）。

**Mac（终端）：**

```bash
cd /tmp && rm -rf wps-addons && gh repo clone rickexpgame/wps-addons -- --depth 1
ADDONS="/Applications/World of Warcraft/_retail_/Interface/AddOns"
mkdir -p "$ADDONS"
for a in WPSParty WPSCombatAssist WPSSettings; do rm -rf "$ADDONS/$a"; cp -R "/tmp/wps-addons/$a" "$ADDONS/"; done
ls "$ADDONS" | grep WPS
```

**Windows（PowerShell）：**

```powershell
cd $env:TEMP
if (Test-Path wps-addons) { Remove-Item -Recurse -Force wps-addons }
gh repo clone rickexpgame/wps-addons -- --depth 1
$addons = "C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns"   # 按实际路径改
New-Item -ItemType Directory -Force -Path $addons | Out-Null
foreach ($a in "WPSParty","WPSCombatAssist","WPSSettings") {
  if (Test-Path "$addons\$a") { Remove-Item -Recurse -Force "$addons\$a" }
  Copy-Item -Recurse "$env:TEMP\wps-addons\$a" "$addons\"
}
Get-ChildItem $addons -Filter "WPS*"
```

不想装 gh：登录 GitHub 网页后打开仓库页面，点「Code → Download ZIP」，解压后把 `WPSParty`、`WPSCombatAssist`、`WPSSettings` 三个文件夹复制进 `AddOns`。
Windows 的 `Program Files` 目录可能要用管理员权限的 PowerShell。

### 3. 检查目录结构

复制完应该是这样（`.toc` 文件直接在每个插件文件夹里，不能多套一层）：

```
_retail_/Interface/AddOns/
├── WPSParty/WPSParty.toc
├── WPSCombatAssist/WPSCombatAssist.toc
└── WPSSettings/WPSSettings.toc
```

常见错误：ZIP 解压后变成 `AddOns/wps-addons-main/WPSParty/...`，游戏读不到。要把里面三个文件夹移到 `AddOns` 下面。

### 4. 游戏里启用

1. 游戏开着就输入 `/reload`；没开就启动游戏。
2. 角色选择画面左下角「插件」，确认三个 WPS 插件都打勾。版本过期提示时勾上「载入过期插件」。
3. 进游戏后输入 `/wps` 打开设置面板；`/wpsp test` 预览队伍框，`/wpsca test` 预览战斗助手提示，再输一次关闭。

### 更新

重新执行第 2 步（会先删掉旧文件夹再复制）。设置保存在 `WTF` 里，不会丢。

### 卸载

删掉 `AddOns` 里的 `WPSParty`、`WPSCombatAssist`、`WPSSettings` 三个文件夹。

---

## 常用命令

| 命令 | 作用 |
|---|---|
| `/wps` | 设置面板 |
| `/wpsp move` / `lock` | 解锁／锁定队伍框位置 |
| `/wpsp scale 1.2` | 队伍框缩放 |
| `/wpsp test` | 预览假队友 |
| `/wpsp reset` | 位置复位 |
| `/wpsca` | 战斗助手状态和全部命令 |
| `/wpsca move` | 拖动大招／专注目标按钮，点蓝色标题条上的「完成」锁定 |
| `/wpsca si 40` | 自身血量低于 40% 时提示保命 |
| `/wpsca cd boss/elite/always` | 大招提示时机 |

大招、保命按钮可以绑键：Esc → 选项 → 按键绑定 → 插件 → WPS 战斗助手。
战斗助手的更多说明见 `WPSCombatAssist/README.md`。

## 说明

- 12.x 客户端战斗中会把血量、光环等数据对插件保密，插件只用客户端允许的方式显示，**不会替你按键**。
- 和其它队伍框插件（HealBot、Grid2、Cell、VuhDo 等）可以同时装，但同时显示两套队伍框会重复，按需要停用一个。
