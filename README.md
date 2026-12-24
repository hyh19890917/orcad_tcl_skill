# orcad_tcl_skill

> OrCAD Capture / Cadence SPB 的 **Tcl 开发手册**，以 [Agent Skill](https://agentskills.io) 形式发布。
> 装进 VS Code Copilot / Claude Code / Codex / **DSH（DeepSeek Harness）** 后，AI 写 Capture 插件时就不再瞎猜 API 了。

![license](https://img.shields.io/badge/license-MIT-blue)
![targets](https://img.shields.io/badge/Capture-16.6%20%7C%2017.2%20%7C%2017.4%20%7C%2022.1%2B-brightgreen)

## 这是什么

Cadence 没有公开的 Capture Tcl API 参考手册（Dbo API 只在安装目录的 DLL 里，函数签名得靠猜）。这个仓库解决的就是这件事：

- **API 面是实测导出来的**，不是凭记忆写的：装一个 Cadence，`load orDb_Dll_Tcl*.dll` 进 tclsh，`info commands` 就是官方命令表；
  再把每条命令零参调用一次，宿主自己会把完整参数表打进错误信息（`Wrong number of arguments :DboLib_GetPackage self name status`），
  于是 **3941 条命令的参数名 + C++ 类型**全拿到了。
- 覆盖 **对象模型、属性三套语义、迭代器协议、指针编组、宿主命令（菜单/控制条/放置）、`executeTcl` 网页面板桥、headless 的 XML⇄OLB 转换**。
- 附 **22 个可直接运行的脚本**（`scripts/` 7 个 + `examples/` 15 个），核心探针/示例在 Tcl 8.4 与 8.6 下验证过。
- [`reference/llm-facts.md`](skills/orcad-capture-tcl-api/reference/llm-facts.md) 是**给模型直接取用的事实库**（硬规则、精确签名、假成功清单、报错映射、决策表、未验证清单）；先读它，需要推导过程再展开对应专题文档。
- 实测踩坑表 [`reference/traps.tsv`](skills/orcad-capture-tcl-api/reference/traps.tsv)：**172 行 × 9 列**（`api area symptom cause fix evidence status official_calls matched_tokens`），含 `verified`、`verified-crash`、`unusable-in-tcl`、`unknown` 等状态。

## 实测亮点（最新增量）

- **判成功**：写 API 返回 `DboState`，不抛 Tcl 异常 —— 读 `$s OK`（0 失败）/`$s Failed`/`$s Code`/`$s Severity` + `$s Message $outCString`；`$s GetExtendedText` 实测常为空串。
- **headless 能新建**：`$sess CreateDesign [mk "path/NEW.DSN"] $st` 造空 `DboDesign`（views=0），`$sess SaveDesign $d` 写出 6144B OLE + `.DSNlck`；重名返回 NULL 且 `Code=1035`；⚠ 空设计上调 `IsFlatDesign` 会崩 0xC0000005。
- **`SaveDesign` 回读警告**：OK=1、文件字节确实写了（可搜到新值），但重新 `GetDesign` 打开读到的还是旧属性/旧页尺寸/旧线样式 —— headless 不能靠重开回读验证；对照：**库的 `SaveLib` + `GetLib` 回读正常**（`NewPackage` 的包重开后仍在，`NewCell`/`NewPart` 裸建的不落盘）。
- **新建库**：`$sess CreateLib [mk "path/L.OLB"] $st` → `DboLib`（type 5）；`MarkAllLibForSave $lib` + `SaveLib $lib` OK=1 写出 5120B `.OLB` + `.OLBlck`。
- **`DboWire_NewJunction $w $cp` 已验证**：OK=1，同会话 `$page GetWireAtJunction $cp $st` 由 NULL 变 `DboWire*`。`DboWire` 的 `SetLineStyle/SetLineWidth/SetColor` 会话内生效（SaveDesign 后重开回退）。
- **BOM**：`DboTclBom_GetBOMJSON $design "{}"` 可用；**非空入参 JSON 一调就 0xC0000005 崩**（headless 与 Capture GUI 均复现）。导出 BOM 走官方 `capGenerateBOM.tcl` 的遍历写法。
- **页面名迭代器**：`DboSchematicPageNamesIter` 第 1 次 `NextName $st` 返回纯字符串，**第 2 次调用 0xC0000005 崩** —— 列页名请用 `NewPagesIter → NextPage → GetName`。
- **展平网络追踪**：`GetDesignFlatNetNameInJSON` 返回裸字符串但带 trailing comma（需修）；HSD_FPGA 17 页 3,861 wire / 435 展平网。配 `examples/net-page-index.tcl`、`scripts/flatnet-index.mjs`、`examples/net-pin-index.tcl`、`examples/design-browser.tcl`（按 FlatNetName 着色）。
- **按坐标查**：`$page NewWiresAtPointIter $CPoint $st`、`NewWiresInAreaIter $CRect $st` → `NextWire`；`NewObjectsAtPointIter`/`NewConnectivityObjectsAtPointIter` → `NextObject`（20=WIRE_SCALAR、16=PORT_INSTANCE_SCALAR…）。
- **属性/occurrence**：`NewEffectivePropsIter` + 4 出参 `NextEffectiveProp`（判 `[$rc OK]==1`）；`DboDBQuery` 必须先调 `sGetAllPinsOfDesign` 预热，否则 `NETS`/`PARTS` 是空数组；`DboNetOccurrence` 的 `GetCanonicalName 1` 输出全小写 `@x.ps15(sch_1):n649924`，与 DBQuery 的 canonical key 一致。
- **重载不可调清单**：`DboPage_NewWireScalar`、`DboSchematic_NewPage`、`DboDesign_GetNetOccurrence`、`DboTclUtils_sGetComponentsAndCountInJSON` 等 overloaded 在 Tcl 侧试遍参数都是 `No matching function`（详见 traps `unusable-in-tcl` 行）。

## 支持版本

| Capture | Tcl | Dbo DLL | 命令数 | 状态 |
| --- | --- | --- | --- | --- |
| 16.6 | 8.4.15 (x86) | `tools\capture\orDb_Dll_Tcl.dll` | 4962 | 实测导出 |
| 17.2 | 8.6.0 (x64) | `tools\bin\orDb_Dll_Tcl64.dll` | 6022 | 实测导出 |
| 17.4 | 8.6.5 (x64) | `tools\bin\orDb_Dll_Tcl64.dll` | 6109 | 实测导出（签名表基于此版本） |
| 22.1 / 23.1 / 24.1 / 25.1 / 26.1 | 8.6.x | 同上 | — | 代码按兼容层写，但**没有实测**；用 `scripts/` 里的脚本可自行导出 |

## 安装

Agent Skills 是开放标准：VS Code 里的 Copilot、Claude Code、Codex，以及 **DSH（DeepSeek Harness）** 都直接吃 `SKILL.md`，
不需要扩展或转换。区别只在"放在哪个目录"。

```powershell
git clone https://github.com/hyh19890917/orcad_tcl_skill
cd orcad_tcl_skill\skills

# 装到当前项目（DSH / Copilot / Claude / Codex 四处一起）
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-vscode-skill.ps1

# 装到用户目录（任意项目可用）
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-vscode-skill.ps1 -Scope User

# 只装某一处
... .\install-vscode-skill.ps1 -Harn dsh
```

脚本默认建**目录联接**指向 `skills\orcad-capture-tcl-api`（一份源、多处可见），`-Mode Copy` 才是物理拷贝。
Workspace 作用域装到**当前工作目录**，所以在你的项目目录里运行本脚本就装到那个项目；`-RepoRoot` 可显式指定。

也可以手工拷：把 `skills\orcad-capture-tcl-api` 整个目录放到下列任一位置。

| Harness | 项目内 | 用户级 |
| --- | --- | --- |
| **DSH（DeepSeek Harness）** | `<项目根>/.dsh/skills/orcad-capture-tcl-api/` | `~/.dsh/skills/orcad-capture-tcl-api/`（`$DSH_HOME` 可覆盖） |
| **DSH**（与其它工具共用的根） | `<项目根>/.agents/skills/orcad-capture-tcl-api/` | `~/.agents/skills/orcad-capture-tcl-api/`（`$DSH_AGENTS_HOME` 可覆盖） |
| GitHub Copilot | `.github/skills/orcad-capture-tcl-api/` | `~/.copilot/skills/orcad-capture-tcl-api/` |
| Claude / Claude Code | `.claude/skills/orcad-capture-tcl-api/` | `~/.claude/skills/orcad-capture-tcl-api/` |
| Codex / 通用 | `.agents/skills/orcad-capture-tcl-api/` | `~/.agents/skills/orcad-capture-tcl-api/` |

### DSH 的根有优先级

DSH 的 `dsh-skill-filesystem` 按 rank 从小到大扫，同名的 skill 取 rank 小的那份：

| rank | 来源 | 路径 |
| --- | --- | --- |
| 100 | project-dsh | `<项目根>/.dsh/skills` |
| 200 | project-agents | `<项目根>/.agents/skills` |
| 300 | custom | `Config.customSkillDirs` |
| 400 | user-dsh | `<dshHome>/skills`（默认 `~/.dsh/skills`） |
| 500 | user-agents | `<agentsHome>/skills`（默认 `~/.agents/skills`） |

项目根 = 最近的含 `.git` 的祖先目录；没有 `.git` 时就是当前工作目录。DSH 的发现器**支持目录联接/符号链接**
（本仓库的安装脚本默认就用联接），所以"一份源、多处可见"在 DSH 上同样成立。
如果不想往固定位置装，也可以在 DSH 的 `dsh-skill-filesystem` 配置里用 `customSkillDirs` 直接指向本仓库的
`skills/orcad-capture-tcl-api`（rank 300，优先于用户级）。

**验证（VS Code / Copilot）**：`Ctrl+Shift+P` → *Developer: Reload Window*，然后在 Chat 输入 `/`，应能看到 `orcad-capture-tcl-api`；
看不到时走 *Chat: Open Customizations → Skills* 确认（最常见原因是目录名与 frontmatter 的 `name` 不一致，会静默不加载）。

**验证（DSH）**：新开一个会话，技能列表里应出现 `orcad-capture-tcl-api`；直接说"给 Capture 写个 Tcl 插件"会按 description 自动加载。
会话中途新增 skill 需要新会话（或重载窗口）才可见。

## 怎么用

点名调用：

```text
/orcad-capture-tcl-api 给 Capture 17.4 写个批量改 PCB Footprint 的插件，要能回滚
```

或者直接说需求（description 里写了触发条件，会自动加载）：

```text
把这个 .olb 里的封装、管脚名、管脚号导成 TSV
为什么我的 $part NewLPinsIter 返回 NULL？
```

## 仓库结构

```text
orcad_tcl_skill/
├─ README.md                      ← 你正在看的
├─ LICENSE                        (MIT)
└─ skills/
   ├─ README.md                   安装/卸载/排错细节
   ├─ install-vscode-skill.ps1    安装器（frontmatter 校验 + junction/copy + 回校）
   ├─ sync-skill-copies.ps1       把 skill 镜像到物理副本并逐文件校验 SHA256
   └─ orcad-capture-tcl-api/      ← 真正的 skill（363 个文件）
      ├─ SKILL.md                 主文件（427 行：路线选择 / 环境自检 / 调用形态 / 对象模型 / 属性 / 迭代器 / 编组 / 保存 / 宿主 / 版本 / 坑 / 文件索引）
      ├─ reference/               47 个文件：签名表 + 事实库 + 专题实测文档
      │  ├─ llm-facts.md          ★ 事实库（硬规则 / 精确签名 / 假成功 / 报错映射 / 决策表 / 未验证）
      │  ├─ traps.tsv             ★ 172 行 × 9 列坑表（可筛 status/area）
      │  ├─ signatures.md / signatures-17.4.csv / signatures-17.4.tsv  3941 条命令签名
      │  ├─ dbo-classes.md + classes/  292 个类的分文件签名表（293 个文件）
      │  ├─ official-usage.tsv    官方 564 个 tcl 的 API 使用度统计（3941 行）
      │  ├─ iterators.md          127 个迭代器 → Next* → delete_*
      │  ├─ marshalling.md        90 个 DboTclHelper_* 与指针所有权
      │  ├─ host-api.md / host-*.md / orjson-usage.md / web-panel-bridge.md  Capture 宿主命令与面板桥
      │  ├─ bom-net-tracing.md / dbo-dbquery.md / dbolutils-json.md   BOM、展平网络、DBQuery、JSON 工具
      │  ├─ property-and-session-api.md / dbo-edit-api.md              属性/变体/写 API 与 DboState 诊断
      │  ├─ geometry-queries.md / page-schematic-queries.md / session-create.md  页面/原理图/几何/会话级新建
      │  ├─ dbo-advanced.md / dbo-value-and-creation.md / symbol-editor-api.md / official-symbol-builder.md
      │  ├─ version-matrix.md / coverage.md / probing-api-gaps.md
      │  └─ commands-{16.6,17.2,17.4}.txt / constants-17.4.txt / ...
      ├─ scripts/                 7 个导出/探针工具（dump-*、export-host-commands、flatnet-index.mjs 等）
      └─ examples/                15 个示例（batch-olb-index / build-symbol / stream-olb / safe-edit-prop /
                                  bulk-edit-csv / design-browser / hier-tree / page-stream / net-page-index /
                                  net-pin-index / place-from-csv / export-pdf / align-objects / probe-design / plugin-skeleton）
```

## 30 秒上手：headless 导出 OLB 清单

```powershell
$root = 'D:\Cadence\Cadence\SPB_17.4'
$env:PATH = "$root\tools\bin;" + $env:PATH
& "$root\tools\bin\tclsh.exe" skills\orcad-capture-tcl-api\examples\batch-olb-index.tcl `
    "$root\tools\bin\orDb_Dll_Tcl64.dll" `
    'D:\Cadence\Cadence\SPB_16.6\tools\capture\library\Discrete.olb' `
    .\discrete.tsv
# packages=1200 symbols=0 -> .\discrete.tsv
```

想先确认环境对不对，只跑两行：

```powershell
$env:PATH = "$root\tools\bin;" + $env:PATH
'load D:/Cadence/Cadence/SPB_17.4/tools/bin/orDb_Dll_Tcl64.dll DboTclWriteBasic; puts [llength [info commands Dbo*]]; exit' |
  & "$root\tools\bin\tclsh.exe"
# 4185
```

## 两个最容易踩的坑（全文见 SKILL.md）

1. **全局命令只按"声明类"注册**：`DboBaseObject_GetName` 存在，`DboDesign_GetName` 不存在，但 `$design GetName $ptr` 照样能用。
   所以代码一律用**对象形态**调用，查表按声明类 grep。
2. **`tcl_platform(wordSize)` 在 Windows 恒为 4**，连 64 位 Tcl 8.6.17 也一样 —— 不能用它判断 DLL 位数，否则 64 位插件永远先试 32 位 DLL。

## 数据来源与可复现性

所有 `reference/` 表都由 `scripts/` 里的两个脚本从本机 Cadence 安装导出，原始输出（`commands-*.txt`、`signatures-*.tsv`）一并入库，
你可以换一个版本自己重跑并 diff：

```powershell
& $tclsh scripts\dump-dbo-api.tcl        $dboDll reference\commands-23.1.txt
& $tclsh scripts\dump-dbo-signatures.tcl $dboDll reference\signatures-23.1.tsv
```

本仓库**不包含** Cadence 的任何二进制、反编译产物或授权文件；只包含 API 名称、签名、行为描述，以及自行编写的 Tcl/PowerShell 代码。
Cadence、OrCAD 是 Cadence Design Systems 的商标，本项目与其无关。

## 已知限制

- `signatures.*` 只导出了 17.4；16.6 / 17.2 有命令面（`commands-*.txt`）但没有逐条签名。
- 22.1 及以上版本未实测（本机没有安装），版本差异请以 `version-matrix.md` 的适配清单为起点自行验证。
- `orPrm::*` 等宿主命令没有官方文档，`host-api.md` 里的参数形态来自真实调用点与实测，跨大版本时请用 `info commands` 做能力检测。
- headless 下 `SaveDesign` 后重新 `GetDesign` 回读看不到本会话改动（文件字节确实变了）—— 需要确认真落盘请在 Capture GUI 打开或用后续版本验证；库的 `SaveLib`/`GetLib` 回读正常。
- `DboTclBom_GetBOMJSON` 非空入参会崩（0xC0000005），只用 `"{}"`；具体 BOM 字段输出走官方 `capGenerateBOM.tcl` 的迭代写法。

## 贡献

欢迎补新版本的数据：跑上面两条 `dump-*` 命令，把生成的 `commands-<ver>.txt` / `signatures-<ver>.tsv` 和 `version-matrix.md` 的对照行一起 PR。
新增示例请确保 **Tcl 8.4 与 8.6 都能 `source` 通过**（`skills/README.md` 里有检查方法）。

## License

[MIT](LICENSE) © 2026 hyh19890917
