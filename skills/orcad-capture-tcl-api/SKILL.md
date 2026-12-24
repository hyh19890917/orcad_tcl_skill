---
name: orcad-capture-tcl-api
description: Write, extend, or debug Tcl against Cadence OrCAD Capture (16.6 / 17.2 / 17.4 / 22.1+). Covers the official Dbo Tcl API (objects, properties, iterators, marshalling), Capture host commands (menus, actions, control bars, placement), the executeTcl web-panel bridge, and headless tclsh jobs that convert XML to/from .olb symbol libraries. Load when touching any Capture .tcl plugin, generating .olb files, editing schematic properties from Tcl, or building a Capture docked panel.
---

# OrCAD Capture Tcl 开发手册

面向"要动真格写 Tcl 插件/批处理"的场景。所有结论都来自本机 Cadence 实测导出，不是凭记忆写的；参考表在 [`reference/`](reference/)，可直接 grep。

## 0. 先读事实库

[`reference/llm-facts.md`](reference/llm-facts.md) 是本 skill 的**事实库**：硬规则、精确签名、假成功清单、报错文本映射、决策表、明确未验证项。先读它拿结论，需要推导过程再展开对应文档。

约定：`[实测]` 本机跑过；`[原文]` Cadence 自带 tcl 调用点；`[推断]` 未单独验证；`[未知]` 禁止当事实输出。
## 0. 先判定你走哪条路线

| 需求 | 路线 | 入口 |
| --- | --- | --- |
| 在 Capture 里加菜单、面板、改原理图属性、定位器件、放置器件 | **进程内插件** | `capAutoLoad\*.tcl` → `package require` / `source` |
| 批量生成/检查 .olb、XML⇄OLB 转换、脱离 GUI 的巡检 | **headless tclsh** | `tclsh script.tcl` + `load orDb_Dll_Tcl*.dll DboTclWriteBasic` |
| 给插件做网页 UI | **控制条 + executeTcl** | 见 [`host-api.md`](reference/host-api.md) 的 3.3 |

进程内插件能拿到"当前设计/选中对象"；headless 只能开文件，拿不到 GUI 状态，但不需要 Capture 在跑、可以并行。

## 1. 三个必须先确认的环境事实

写任何代码前先钉死这三件事，否则 90% 的坑都从这来：

1. **Capture 版本** → 决定可用的 Tcl 语法与命令签名。
2. **Tcl 版本** → 8.4 没有 `dict`/`try`/`binary decode base64`/`source -encoding`。
3. **Dbo DLL 的位数** → 32 位 Tcl 只能 `load` 32 位 DLL。

```powershell
# 版本 = 主程序文件版本；Tcl = 自带 tclsh 的 patchLevel
(Get-Item 'D:\Cadence\SPB_17.4\tools\bin\Capture.exe').VersionInfo.ProductVersion
'puts $tcl_patchLevel; exit' | & 'D:\Cadence\SPB_17.4\tools\bin\tclsh.exe'
```

实测矩阵（[`version-matrix.md`](reference/version-matrix.md) 有完整对照与增量）：

| Capture | Tcl | Dbo DLL |
| --- | --- | --- |
| 16.6 | 8.4.15 x86 | `<root>\tools\capture\orDb_Dll_Tcl.dll` |
| 17.2 | 8.6.0 x64 | `<root>\tools\bin\orDb_Dll_Tcl64.dll` |
| 17.4 | 8.6.5 x64 | `<root>\tools\bin\orDb_Dll_Tcl64.dll` |

**坑（会让人白折腾半天）**：`tcl_platform(wordSize)` 在 Windows 上**恒为 4**，连 64 位 Tcl 8.6.17 也返回 4。不要用它判断 ABI（见过真实的批量后端用 `wordSize` 选 DLL，结果永远先试 32 位那个）。判位数用 PE 头或直接按"先 64 后 32 / 先 32 后 64"逐个 `load` 试。

## 2. 自检：这一步必须过

```powershell
# 64 位 release；16.6 换成 tools\capture\orDb_Dll_Tcl.dll 与 32 位 tclsh
$env:PATH = 'D:\Cadence\SPB_17.4\tools\bin;' + $env:PATH   # DLL 依赖同目录
'load D:/Cadence/SPB_17.4/tools/bin/orDb_Dll_Tcl64.dll DboTclWriteBasic; puts [llength [info commands Dbo*]]; exit' |
  & 'D:\Cadence\SPB_17.4\tools\bin\tclsh.exe'
```

- 成功：输出命令数（16.6=3927，17.2=4483，17.4=4185 个 `Dbo*`，总命令数见矩阵）。
- `invalid argument` = 位数不匹配（Tcl 对此只有这一句提示）。
- `couldn't load file` = 依赖 DLL 不在 `PATH`（把 `tools\bin` / `tools\capture` 加进去）。

## 3. 调用形态：两种写法都合法，先记住这个

Dbo 把 C++ 成员注册成**全局命令** `Dbo<类>_<方法>`，同时每个对象本身就是一条 Tcl 命令（名字形如 `_1a2b_p_DboLib`）。所以：

```tcl
# 对象形态：self 隐含
set st [$lib GetPackage $name $state]

# 全局形态：self 显式（和对象形态完全等价）
set st [DboLib_GetPackage $lib $name $state]
```

返回值规律（实测）：**返回字符串/数值的方法同时返回一个 `DboState` 对象**，必须 `$st -delete`；返回对象的方法返回对象名或 `"NULL"`。

```tcl
set state [$obj GetName $name]      ;# $state 是 DboState
if {![$state OK]} { ... }           ;# 或 [$state Failed]
$state -delete                      ;# 不删会泄漏
```

**全局命令只按"声明类"注册**（这条决定你查表的方式）：

- `DboBaseObject_GetName` 存在，`DboDesign_GetName`、`DboSchematic_GetName` **不存在** —— 因为 `GetName` 声明在基类；
- 但运行时 `$design GetName $ptr` **完全可用**：对象命令沿继承链解析方法。

所以：**写代码一律用对象形态**（`$obj Method`），[`signatures.md`](reference/signatures.md) 当"方法名 + 参数"字典来 grep（按声明类搜索），不要因为查不到 `DboXxx_某方法` 就以为方法不存在。

**签名从哪查**：[`signatures.md`](reference/signatures.md)（按类分组，含 C++ 类型）或 [`signatures-17.4.csv`](reference/signatures-17.4.csv)。想要任意 release 的真实签名，跑 [`dump-dbo-signatures.tcl`](scripts/dump-dbo-signatures.tcl) —— 它零参调用每条命令，宿主会把完整参数表打进错误信息：

```text
% DboLib_GetPackage
Wrong number of arguments :DboLib_GetPackage self name status  argument 1
```

## 4. 最小可运行骨架

### 4.1 进程内插件（有 GUI，能读当前设计）

```tcl
namespace eval ::demo {}
proc ::demo::Init {} {
    # 1) 注册 action（宿主按 id 回调）
    RegisterAction "demoOpen" "::demo::Enabled" "" "::demo::Run" ""
    # 2) 建 XML 菜单（FindXMLMenu 返回 "NULL" 表示不存在）
    if {[FindXMLMenu [list "demo"]] eq "NULL"} {
        InsertXMLMenu [list [list "demo"] "" "" [list "popup" "Demo" "0"]]
        InsertXMLMenu [list [list "demo" "Run"] "" "" [list "action" "Run" "0" "demoOpen" "demoOpen"]]
    }
    if {[llength [info commands RefreshMenu]]} { RefreshMenu }
}
proc ::demo::Enabled {args} { return true }
proc ::demo::Run {args} { ::demo::DumpDesign }
```

> 也可以只在 `capAutoLoad` 里 `source` 上面的文件并调用 `::demo::Init`。注意宿主在 `capAutoLoad` 之后会重建菜单，若要自动出现，用 `after 1000` 重试（实践中用 4 次上限）。

### 4.2 headless 批处理（无 GUI，只能开文件）

```tcl
set root "D:/Cadence/SPB_17.4"
foreach n {orDb_Dll_Tcl64.dll orDb_Dll_Tcl.dll} {
    foreach sub {bin capture} {
        set dll [file join $root tools $sub $n]
        if {[file exists $dll] && ![catch {load $dll DboTclWriteBasic}]} { set loaded 1; break }
    }
    if {[info exists loaded]} break
}
set s  [DboTclHelper_sCreateSession]
set st [DboState]
set p  [DboTclHelper_sMakeCString "C:/work/lib.olb"]
set lib [DboSession_GetLib $s $p $st]
if {$lib eq "NULL" || [$st Failed]} { error "open failed" }
# ... 干活 ...
DboSession_RemoveLib $s $lib
DboTclHelper_sDeleteCString $p
$st -delete
DboTclHelper_sDeleteSession $s
```

完整可用版见 [`batch-olb-index.tcl`](examples/batch-olb-index.tcl)（把 OLB 里的 Package/Part/Pin 全量导出成 TSV）。

## 5. 对象模型地图

| 层 | 类 | 拿法 | 关键方法 |
| --- | --- | --- | --- |
| 会话 | `DboSession` | 进程内 `$::DboSession_s_pDboSession`；批处理 `DboTclHelper_sCreateSession` | `GetLib` `GetOpenLib` `CreateLib` `RemoveLib` `SaveLib` `GetActiveDesign` `GetOpenDesigns` |
| 库 | `DboLib` | `DboSession_GetLib` / `CreateLib` | `NewPackagesIter` `NewPartsIter` `GetPackage` `CopyPackageAll` `SavePackageAll` `SetPCBFootprint` `MarkModified` |
| 设计 | `DboDesign` | `DboSession_GetActiveDesign`（GUI）/ `GetDesign` | `NewViewsIter` `GetSchematic` `NewPartInstsIter` `NewCachesIter` |
| 原理图 | `DboSchematic` | `DboDesign_GetSchematic` 或 `DboViewToDboSchematic` | `NewPagesIter` `GetPage` `Expand` |
| 页 | `DboPage` | `DboSchematic_GetPage` / `NewPagesIter` | `NewPartInstsIter` `NewWiresIter` `NewNetsIter` `NewPortsIter` `GetOwner` |
| 实例 | `DboPartInst` | `DboPage_NewPartInstsIter` | `GetId` `GetObjectType` `GetEffectivePropStringValue` `NewDisplayPropsIter` |
| 层级发生 | `DboInstOccurrence` | `DboOccurrenceToDboInstOccurrence` | `GetPartInst` `GetId` `IsPrimitive` `NewChildrenIter` |
| 符号 | `DboLibPart` / `DboPackage` / `DboDevice` | `DboLib_NewPartsIter` / `GetPackage` / `DboPackage_NewDevicesIter` | `NewLPinsIter` `GetPinPosition` `NewDevicesIter` `GetCellName` |
| 管脚 | `DboSymbolPin` | `DboLibPart_NewLPinsIter` | `GetPinName` `GetPinType` `GetIsVisible` `GetHotSpot` `NewDisplayProp` |
| 属性标注 | `DboDisplayProp` | `Dbo*_GetDisplayProp` / `NewDisplayProp` | `SetLocation` `SetRotation` `SetFont` `SetDisplayType` `SetColor` |
| 值 | `DboValue` | `DboTclHelper_sMakeDboValue` | `SetColor` `GetString`（颜色表 0–48） |
| 状态 | `DboState` | `DboState`（构造）/ 各方法返回 | `OK` `Failed` `-delete` |

对象类型码 = 宿主预置常量：`$::DboBaseObject_LIBRARY`(5)、`_PAGE`(10)、`_PLACED_INSTANCE`(13)、`_PACKAGE`(31)、`_INST_OCCURRENCE`(66) 等，共 154 个。**用常量名判断，别写数字**（数字会随版本变）。完整表见 [`constants.md`](reference/constants.md)。

### 5.1 显示属性放到器件旁边（别自己算坐标）

`DboPartInst_PositionDisplayProp <page> <displayProp>` 让 Capture 用它自己的算法把显示属性贴到器件旁，效果等同"手动取消选中后属性自动归位"。17.4 实测可用，比自己算 anchor 坐标稳得多：

```tcl
set dp [$inst NewDisplayProp $st $namePtr $org $::DboValue_NOROTATION $lf 8]
$dp SetDisplayType $::DboValue_VALUE_ONLY
set page [$inst GetOwner]
DboPartInst_PositionDisplayProp $page $dp     ;# 关键：交给宿主定位
```

- 多 pin（IC）器件效果特别好；2 pin 阻容可以继续用"逐行下推"的自算方式。
- 顺序不能反：先 `NewDisplayProp`，再定位。
- 想微调就在定位后 `$dp GetLocation $st` 读回坐标、叠加偏移再 `SetLocation`。
- 同一器件连续放多个属性（Value / PCB Footprint / 自定义）时，每次造完就定位一次，Capture 会自己错开。

## 6. 属性模型：三套语义，别混

| 诉求 | API | 说明 |
| --- | --- | --- |
| 读"生效值"（含继承） | `GetEffectivePropStringValue <name> <out>` | 实例/l库/共享页合并后的值 |
| 写"实例覆盖" | `SetEffectivePropStringValue <name> <value>` | 在实例层建档 |
| 只读/删"本地值" | `GetUserPropStringValue` / `DeleteUserProp` | 删本地值才会回落到继承值 |
| 删继承覆盖 | `DeleteEffectiveProp <name>` | 影响所有引用同一定义的对象 |
| 遍历全部生效属性 | `NewEffectivePropsIter` + `NextEffectiveProp <name> <value> <type> <editable>` | `type`/`editable` 是复用型指针（见 §7） |
| 标注（显示） | `GetDisplayProp` / `NewDisplayProp` / `DeleteDisplayProp` | 与"值"分开：可见性、位置、字体、颜色 |

写属性的固定套路（**先读 before，再写，再回读校验，失败回滚**）：

```tcl
set before [::x::Text $obj GetEffectivePropStringValue $name]
set st [$obj SetEffectivePropStringValue $namePtr $valuePtr]
if {![$st OK]} { $st -delete; error "write rejected" }
$st -delete
$obj MarkModified
if {[::x::Text $obj GetEffectivePropStringValue $name] ne $value} { error "readback mismatch" }
```

[`safe-edit-prop.tcl`](examples/safe-edit-prop.tcl) 是带回滚的完整版。

## 7. 指针与值编组（`DboTclHelper_*`，90 个）

| 类型 | 造 | 读 | 删 |
| --- | --- | --- | --- |
| C 字符串 | `sMakeCString <str> ?0?` / `sMakeCStringAppOwned` | `sGetConstCharPtr` | `sDeleteCString` |
| 整数/布尔/无符号 | `sMakeInt` `sMakeBool` `sMakeULong`（都有 `AppOwned` 变体） | `sGetInt` `sGetBool` `sGetULong` | `sDeleteInt` `sDeleteBool` `sDeleteULong` |
| 坐标/矩形/尺寸 | `sMakeCPoint` `sMakeCRect` `sMakeCSize` | `sGetCPointX/Y` `sGetCRectTopLeft/BottomRight` `sGetCSizeX/Y` | `sDeleteCPoint` `sDeleteCRect` `sDeleteCSize` |
| 字体 | `sMakeLOGFONT <face> <h> <w> <esc> <orient> <weight> …`（14 参） | `sGetLFHeight` `sGetLFName` `sGetLFWeight` … | `sDeleteLOGFONT` |
| 值/类型 | `sMakeDboValue` `sMakeDboValueType` | `DboValue_GetString` 等 | `sDeleteDboValue` `sDeleteDboValueType` |
| 容器 | `sMakeStdStr` `sMakeStdVector` `sPushBackToVector` `sMakeCStringSet` `sAddToStringMap` | `sGetVectorSize` `sGetStringMap` | `sDeleteStdStr` `sDeleteStringMap` `sDeleteCStringSet` |

**所有权规则（最容易踩）**：默认造的指针会被宿主**登记**，在编辑器关闭时统一释放；自己也会释放 → 二次释放崩溃。两种正确做法：

1. 用 `sMakeCString <str> 0`（第二参 0 = 不登记）或 `sMakeCStringAppOwned`，自己 `sDeleteCString`；
2. 或者全部登记、结束时统一 `DboTclHelper_sReleaseAllCreatedPtrs`。

另外：`sMakeDboValueType` / `sMakeInt` 在 25.1 没有单独释放 API，**做成会话级复用**（每次 `NextEffectiveProp` 前重置），不要每行都造。

## 8. 迭代器协议

```tcl
set it [$page NewPartInstsIter $st]      ;# New*Iter
for {set o [$it NextPartInst $st]} {$o ne "NULL"} {set o [$it NextPartInst $st]} {
    # ...
}
delete_DboPagePartInstsIter $it          ;# 用同名 delete_ 命令
catch {$it -delete}                      ;# 部分版本两者只生效其一
```

- 迭代器类名 = `Dbo<X>Iter`，`Next` 方法名随类型不同（`NextPart` / `NextPage` / `NextProp` / `NextWire` …）。全表见 [`iterators.md`](reference/iterators.md)。
- 通用成员：`GetKey` `Next`。
- **不要**用错的 `delete_`：每个迭代器只认自己那条（`delete_DboPagePartInstsIter` ≠ `delete_DboLibPartsIter`）。

## 9. 事务、保存、回滚

```tcl
# 设计
$obj MarkModified
DboSession_MarkAllLibForSave $s $design    ;# 或 $obj 所在的 lib
DboSession_SaveDesign $s $design
# 库
$lib MarkModified
DboSession_MarkAllLibForSave $s $lib
DboSession_SaveLib $s $lib
```

铁律：**改完必须回读**（`GetEffectivePropStringValue` 再读一次比对），不一致就按逆序恢复并放弃保存。Cadence 的 DB 层会拒绝某些写入而不报错（`DboState` 为 OK 但值没变），只信回读。

## 10. GUI 集成（菜单 / 控制条 / 网页面板）

- 菜单：`RegisterAction` + `InsertXMLMenu` / `FindXMLMenu` / `DeleteXMLMenu` / `RefreshMenu`，动态菜单挂 `_cdnCapTclAddPageCustomMenu` / `_cdnCapTclAddDesignCustomMenu` + `AddAccessoryMenu`。
- 面板：`package require orPrmWebComp 1.0` + `orPrm::CreateControlBar` / `LoadResource` / `ShowWidget` / `Execute`；CEF 机型用 `::orPrm::WF_CEF` 标志。
- 网页 → Tcl：宿主桥 `executeTcl`（CEF `OrDzServerInterface.nativeCall`，IE `window.external.orPrmConnector`）。
- 完整命令表、参数形态与坑见 [`host-api.md`](reference/host-api.md)。

## 11. 版本适配清单（照这个顺序改，别猜）

1. `capture/<root>/tools/capture/tclscripts` 里是否有你要用的命令 → 没有就换路线。
2. 字符串/菜单：16.6 的菜单标题**只用 ASCII**（宿主有 ANSI/UTF-8 转换缺陷），中文放进网页或 `.tcl` 内部数据。
3. `PlacePartEx` 签名：早期 17.4 只有 6 参重载，≥22.1 有 7 参（第 7 参控制是否继承 Characteristic 显示行）。16.6/17.2 用 `PlaceNew`。
4. `XMATIC_XML2OLB`：16.6 只有 2 参重载，新版 5 参（xml,olb,mode,log,callback）；重试前先确认错误文本是 `No matching function for overloaded`，不要把解析错误也重试成另一签名。
5. 8.4 环境：`dict`→数组/列表、`try`→`catch … options`、`binary encode base64`→`base64::encode -maxlen 0`、`source`→切 `encoding system`。
6. CEF 生命周期：17.4 退出/Ota 重开时宿主会卸载 libcef 后再回调（崩溃点）。要么别在 `PreExit` 里 `DestroyWidget` 活跃控制条，要么 `load` 一个保活 DLL。

## 12. 已知坑（每一条都有出处）

1. `tcl_platform(wordSize)` 在 Windows 恒 4 —— 别判 ABI。
2. `sMakeCString` 默认登记 → 与宿主二次释放；用 `0` 或 `AppOwned`。
3. 忘记 `$state -delete` / 忘记 `delete_Dbo*Iter` → 长会话泄漏、最终卡死。**显示属性相关流程最容易漏**（`NewDisplayProp`/`SetLocation` 前后都会新造 state）：一个 proc 里复用同一个 `DboState`，`return` 前统一 `-delete` 最省心。
4. 25.1 的 `DboValue_SetColor` 返回未初始化的 state；用 `GetString` 当权威结果。
5. 设计属性 >32767 字节时 Capture 25.1 会崩 → 分块写：首字段放"块数+版本"，每块 base64，单块约 16 KB，写后回读校验。
6. `CopyPackageAll` 会丢内置管脚标注 → 复制后逐管脚补 `NewDisplayProp`。
7. 16.6 会对负字号做取整缩水；用 `GetLFHeight` 二分补偿。
8. 没有 `Redraw` 命令，但 **`Menu View::Zoom::Redraw` 可用**（17.4 实测）：新增/删除显示属性（`NewDisplayProp`/`DeleteDisplayProp`）后必须调它才会立刻刷新，否则要等取消选中才显示出来。批量操作收尾时再用 `ui::SchematicActivate [capGetMostRecentSchFrameID]` 刷一次更保险。
9. `http::geturl` 会进 `vwait`；在退出/销毁路径上用它可能重入宿主事件循环 → 用 `socket -async` + 手写 HTTP。
10. 菜单/action 的 `InsertXMLMenu` 是幂等的：先 `FindXMLMenu` 判 `"NULL"`，升级时先 `DeleteXMLMenu` 再插，否则会出现重复项。
11. 别在 `capAutoLoad` 阶段做长耗时操作（`package require`、`file`、网络），宿主还没进事件循环；用 `after`。
12. `DboSession_GetActiveDesign` 只在 GUI 进程内有意义；headless 下用 `GetDesign`/`GetLib`。
13. **库里的东西不一定叫 Package**：`capsym.olb`（电源/地/图框符号）用 `NewPackagesIter` / `NewPartsIter` / `NewCellsIter` 全部枚举为 0，只有 `NewSymbolsIter` 能列出 38 个 Symbol（`GND_EARTH`、`TitleBlock0`…）。写"库清单"类功能时必须做 Package→Symbol 兜底，否则会漏掉整类库。
14. 枚举计数别只信 `NewPackagesIter` 的首项：先在 `Discrete.olb` 这类常规库上验证逻辑（实测 1200 packages / 9492 行），再对特殊库跑兜底分支。

## 13. 验证

```powershell
# 语法/装载检查（不需要 Capture）：把 source 包一层，8.4 与 8.6 各跑一遍
Set-Content -Path _check.tcl -Encoding ascii -Value @'
if {[catch {source D:/work/yourscript.tcl} e]} { puts "FAIL: $e"; puts $::errorInfo } else { puts OKLOAD }
exit 0
'@
& 'D:\Cadence\Cadence\SPB_16.6\tools\tcl84\bin\tclsh84.exe' _check.tcl   # 8.4 语法关
& 'D:\Cadence\Cadence\SPB_17.4\tools\bin\tclsh.exe'        _check.tcl   # 8.6 语法关
```

- 单元级：把 Dbo 调用包一层，先跑 headless 版（文件级）验证逻辑，再进 GUI。[`batch-olb-index.tcl`](examples/batch-olb-index.tcl) 就是可跑的回归基线（对同一批 OLB 输出 diff）。
- 集成级：在 Capture 里 `source` 后 `puts` 关键状态；把 `$::errorInfo` 原样打到日志（Tcl 的错误链比 `catch` 的结果有用得多）。
- 宿主能力检测统一用 `if {[llength [info commands <cmd>]]}`，不要按版本号硬分叉。
**编码陷阱（headless 脚本特有）**：`tclsh` 按系统编码读脚本。脚本里若把中文写进要输出的 HTML/JSON 字符串，宿主会按 GBK 解释 UTF-8 字节再按 UTF-8 写出 → 双重编码，页面上显示成乱码；Tcl 注释里的中文不受影响。对策：**输出模板一律只用 ASCII**（标签写英文），或先 `encoding system utf-8` 再 `source`（见 §4.1 的 `SourceUtf8`），或把非 ASCII 写成 `\uXXXX` 转义。

## 14. 官方脚本里的范式（564 个文件实测统计）

Cadence 自己用这套 API 写了 564 个官方 tcl（`tools\capture\tclscripts`，约 4.2 MB）。统计它们的写法，能直接回答"哪些是官方惯例、哪些只适合一次性脚本"：

- 字符串：`sMakeCString` 1315 次 vs `sDeleteCString` 141 次，其中只有 78 次带 `0` → **官方多数依赖宿主清理**；
- 状态：441 个 `DboState`，显式判 `OK`/`Failed` 仅约 34 处 → **官方大量忽略状态**；
- 属性：`GetEffectivePropStringValue` 109 次，`GetUserPropStringValue` **0 次** → 官方只用 effective 语义，几乎不碰本地值；
- 迭代器：`delete_Dbo*Iter` 176 次 → 按类型释放是官方惯例。

**结论**：官方样本是"跑完就退"的短生命周期写法；常驻插件必须自己管指针、判状态、写后回读（见 §12 的坑）。

另外三样现成的东西别自己造：宿主预置常量（`::IterDefs_*` / `::DboValue_*`，别硬编码 90/270 这类魔法数）、官方封装包（`capDB` 的 `capLibPropUtil`/`capDboGeom`、`orPrmDboUtils`）、官方标注位置算法（包围盒右下角 + 已有标注最大 Y + 10）。

完整频次表、常量清单、七组"官方 → 常驻插件"对照、可抄范式与反模式清单见 [`official-patterns.md`](reference/official-patterns.md)。

还有一批**存在但官方 tcl 从未使用**的进阶族——事务与撤销（DboPageTransaction）、BOM/器件 JSON（DboTclBom、DboTclUtils_*JSON）、位号状态机（DboRefDes*）、路径与内存目录（DboPathMgr/DboDirectory）、扩展属性、以及官方 web 宿主（orPrmWebApp）。用它们能省掉大段自研代码，但没有官方示例，需先自测：见 [dbo-advanced.md](reference/dbo-advanced.md)。

## 15. 文件索引（全量）

> 同内容按主题分组、并标注「实测 / 原文 / 推断 / 查阅」依据等级的版本见 [`reference/README.md`](reference/README.md)。本节是**全量清单 + 每篇包含什么**。

### 15.1 Dbo 面（对象模型与 API）

| 文件 | 里面有什么 |
| --- | --- |
| [`llm-facts.md`](reference/llm-facts.md) | **事实库（先读这个）**：12 条硬规则、5 条假成功清单、精确签名（Dbo/Place/CapPdf/OrEntry/orjson/符号编辑器）、7 条报错文本映射、9 条决策表、7 条明确未验证、可运行入口表 |
| [`signatures.md`](reference/signatures.md) | **主查表**：3,941 条命令的官方参数名 + C++ 类型（17.4），按声明类分组；重载未暴露的条目单独标注 |
| [`signatures-17.4.csv`](reference/signatures-17.4.csv) / [`.tsv`](reference/signatures-17.4.tsv) | 同上，机读格式（command, class, method, params），便于 grep/脚本消费 |
| [`classes/`](reference/classes/README.md) | **按类拆分的方法表（292 个文件 / 3,941 条）**：每个方法带 `official`（官方调用次数）与 `shared`（同类名共用类数）两列；模型按需只加载一个类，避免每次吞 245 KB；索引见 [classes/README.md](reference/classes/README.md) |
| [`dbolutils-json.md`](reference/dbolutils-json.md) | **DboTclUtils 的 JSON 助手**：`std::string&` 出参必须 `sMakeStdStr <CString>`；`GetPropertyBlockHierachy` 实测 11.8 KB 属性树（含按值分布 `refCount`）；`sGetDesignPartPropertyJSON`→`{"Pkgs":[]}`；`GetReferencePrefix`/`GetReferenceFromID`（2 参）；容器 helper 全表；§5 另测四条：`sGetTIPartsData`（6 字符串→std::string*）、`sGetSelectedPartPropertyJSON`（arg2=DboDWord）、`sFindSimilarPartBasedOnProp`（arg4=CStringSet）、`GetComponentsAndCountInJSON`（Tcl 不可调）；§6 第二批：vector<string> 参数位、`GetDesignHierarchyInJSON` 单参、`GetDesignFlatNetNameInJSON` 9.5KB 网络 JSON、BOM 非空入参会崩进程；§8 第三批：`GetTclInterpreter`、`sSetInterpAndGetPkgVersion`（版本串 `17.4.2019033 (4064022)`）、`EvalTCLCommand` 不可调 |
| [`official-usage.tsv`](reference/official-usage.tsv) | **官方使用度（3,941 行 / 6 列）**：每个方法在 564 个官方 tcl 里被用多少次 + 共用类数 + **最多 3 个 `文件:行号` 调用点**；2,217 名中仅 338 被用过、50 个类零使用——判断"官方这条路走不走得通"并可直接跳源码 |
| [`bom-net-tracing.md`](reference/bom-net-tracing.md) | **BOM 与网络追踪**：`DboTclBom_GetBOMOptionsJSON`（52 SelectionProps / 5 OutPutFormatProps）、`GetBOMJSON "{}"`（405 B，31 器件挤成 `!!` 一个桶）、官方 `capGenerateBOM.tcl` 的 variant 属性读取 + `NewChildrenIter` 递归；跨页网络：`GetDesignFlatNetNameInJSON`（9.5 KB / 223 KB，**trailing comma 坏 JSON，正则修**）、`$design IsFlatDesign $st` 点火后 `NewFlatNetsIter`（HSD 458 个）、页/wire/net 三跳（`GetNet`/`GetNetName`/`GetOwner`→页名）、`DboDBQuery` 要 `std::string*` |
| [`property-and-session-api.md`](reference/property-and-session-api.md) | **属性枚举 + 会话/设计 API**：`NewEffectivePropsIter`→`NextEffectiveProp`（4 出参：CString name/value、DboValueType、int editable，`[$rc OK]==1` 循环，`delete_DboEffectivePropsIter`）；PS15 实测 PartInst 51 属性 / Net 2 / Design 31 / Page 31（含 `X-Coordinate Size=16500` 等页面尺寸、边框、颜色）；`$sess GetActiveDesign`（打开前 NULL）、`NewDesignsIter`→`NextDesign`、`GetDesignDataVersion`=4；§3 含 occurrence 属性 / CISDesign 变体 / Capture 选择集命令 |
| [`dbo-dbquery.md`](reference/dbo-dbquery.md) | **`DboDBQuery` 全设计查询**：`sGetAllPinsOfDesign` 先预热，之后 `sGetAllFlatNetsOfDesign`/`sGetAllPartsOfDesign` 才有数据（不预热是空数组）；JSON = canonical 路径→值（引脚 `R701.1`、展平网络名、位号）；PS15 97/19/31 条，HSD 2246/458/430 条；`sGetAllPinsOfFlatNet` 等三个 overload 不可调 |
| [`dbo-edit-api.md`](reference/dbo-edit-api.md) | **编辑探针 + DboState 诊断**：`DboState` 读 `OK/Failed/Code/Severity/Message`；`DboWire_NewName` 参数表确认（self+5 参）但 headless 失败 `ERROR(ORDBDLL-1071): There must be a visible source for the net name.`；`DboWire_NewJunction` 已验证 OK=1（同会话 GetWireAtJunction 变 DboWire）；写 API 需副本 + SaveDesign 回读 |
| [`geometry-queries.md`](reference/geometry-queries.md) | **按点/按区域查询**：`$page NewWiresAtPointIter $CPoint $st`、`NewWiresInAreaIter $CRect $st`（`sMakeCRect 0 0 3000 3000`）→ `NextWire`；`NewObjectsAtPointIter` / `NewConnectivityObjectsAtPointIter` → `NextObject`（类型 20=WIRE_SCALAR、16=PORT_INSTANCE_SCALAR…）；迭代器 `delete_*` 配对 |
| [`page-schematic-queries.md`](reference/page-schematic-queries.md) | **页面/原理图查询杂项**：`$page GetWireCount $st`（PS15=158）；`DboSchematicPageNamesIter` 第 2 次 `NextName` 崩（改用 `NewPagesIter`）；`GetLowestPageNumberFromDboNets`；`DboPage_IsValidNetName` 是全局命令且恒返回 1；occurrence 的 Reference/PathName/PartInstName 字段 |
| [`session-create.md`](reference/session-create.md) | **会话级新建（headless 可行）**：`$sess CreateDesign [mk path] $st` → 空 DboDesign（views=0、RootOccurrence NULL；SaveDesign 写 6144B OLE + `.DSNlck`；重名 Code=1035；空设计 `IsFlatDesign` 会崩）；`SaveDesignAs $d [mk path]`（2 参）；`CreateLib [mk path] $st` + `MarkAllLibForSave $lib` + `SaveLib $lib`；`DboWire_NewJunction` 已验 OK=1；`DboWire` 其余 getter 表 |
| [`traps.tsv`](reference/traps.tsv) | **可筛的坑表（166 行 / 9 列 TSV）**：api / area / symptom / cause / fix / evidence / status / official_calls / matched_tokens，含假成功、报错映射、崩溃点、版本差异、明确 unknown 项 |
| [`dbo-classes.md`](reference/dbo-classes.md) | 291 个类的成员总表：类 → 方法 → 参数，用来反查"这个东西在哪个类上" |
| [`dbo-commands-17.4.csv`](reference/dbo-commands-17.4.csv) / [`-16.6.csv`](reference/dbo-commands-16.6.csv) | 类·方法·种类·命令名四列，跨版本 diff 用 |
| [`iterators.md`](reference/iterators.md) | 127 个迭代器 → `Next*` 方法名 → 对应的 `delete_Dbo*Iter`，含"必须删除"提醒 |
| [`marshalling.md`](reference/marshalling.md) | 90 个 `DboTclHelper_*`：CString/CPoint/CRect/LOGFONT/DboValue 的构造-读取-释放配对，与"谁拥有指针"规则 |
| [`constants.md`](reference/constants.md) · [`constants-17.4.txt`](reference/constants-17.4.txt) | 437 个宿主常量：对象类型（`LIBRARY=5`/`PAGE=10`/`PLACED_INSTANCE=13`…）、155 个 `DboValue_*`、128 个 `IterDefs_*` |
| [`dbo-advanced.md`](reference/dbo-advanced.md) | 进阶族：事务与撤销、**BOM/JSON 助手实测**（`GetBOMOptionsJSON` 5,169 B 的 CIS 属性白名单；`GetBOMJSON` 的 `metadata/tableHeader/tableData`）、位号、路径与内存目录、属性三层与 `NewDisplayProp` 实参纠正 |
| [`dbo-value-and-creation.md`](reference/dbo-value-and-creation.md) | `GetEffectivePropValueType` 的真实参数（`ValueType&` + 两个 `int&`）、`sMakeDboValueType` 用法、`NewJunction` 可用 / `NewName` 假成功 / `NewOffPageConnector` 真重载、`sReleaseAllCreatedPtrs` |
| [`official-patterns.md`](reference/official-patterns.md) | 官方 564 个 tcl 的用法统计：谁被用最多（`DboState` 441、`sMakeCString` 1315）、七组"官方 → 常驻插件"对照、可抄范式与反模式 |
| [`official-symbol-builder.md`](reference/official-symbol-builder.md) | 官方 PSpice 符号生成器的十步序列，**外加两个跑出来的坑**：`NewDevice` 不建就看得到 Package 里没 Part、`SaveLib` 前不 `MarkAllLibForSave` 就静默不写 |
| [`official-workflows.md`](reference/official-workflows.md) | 应用级 `C*` 类（CIS 分组、差异比较、搜索）、StringMap 用法、成套流程 |
| [`official-ui-layout-export.md`](reference/official-ui-layout-export.md) | 四套官方范式：偏好表单（`COrConfigField_CFT_*` + 树/表 + JSON）、对齐/分布选项模型、PDF 标注 + 跨进程对象、`orPrmDboStreamer` 的对象流分层 |

### 15.2 宿主面（Capture 进程内的命令、面板、事件）

| 文件 | 里面有什么 |
| --- | --- |
| [`host-commands-surface.md`](reference/host-commands-surface.md) | **盘点**：Capture 内 9,830 条 vs headless 6,112 条；`Place*` 63 条全清单；关键命令存在性逐条核对（`ExecuteAction` 确认不存在）；`cap*` 533 条的亮点；v2 探测恢复的 20+ 条真实签名；`GetActivePMDesign` 是宿主→Dbo 的桥 |
| [`host-place-api.md`](reference/host-place-api.md) | 放置族完整签名：`PlaceWire(x1 y1 x2 y2)`、`PlaceJunction/NoConnect(x y)`、`PlaceNetAlias(x y name)`、`PlaceOffPage/Port/Power/Ground(x y lib symbol name)`、`PlaceBlock(x1 y1 x2 y2 lib view inst type)`、`PlacePart` 六参 + `AddLib/Select*Index/SelectPartByNameAndLib` 索引状态机、`PlaceNetgroup*` 需页上下文；4 项未验证点 |
| [`host-pdf-api.md`](reference/host-pdf-api.md) | `CapPdf*` 六签名（真机探测：`pStartPtX…pId pAttributeMarkType`）、7 个选项、**纸张索引 0..69**、ini 12 个 `capPDF*` 键、编排链路 `printPdf→CapPdfPrint→printPdfFromPS(gs)`、真机三次记录（含 0 字节 PS 全过程与结论） |
| [`host-event-hooks.md`](reference/host-event-hooks.md) | **事件钩子目录**：约 100 个 `_cdn*` 保留名（设计打开/保存/另存/关闭/退出/空闲、页创建、连接性变更、选择、上下文菜单、`_cdnCapAction/Update*` 成对、PDF 两钩子）；官方 `capOnlineDRC` 的挂法；`SubscribeForDBChange` 订阅点；`COrDRCTclInterface_*` 九个接口 |
| [`host-actions.md`](reference/host-actions.md) | `RegisterAction` 5 参数形态（两处官方来源一致）、`InsertXMLMenu` 嵌套结构 + `RefreshMenu`、handler/enabler 的 `{args}`/`return true` 契约、重复注册用 `catch`、**headless 不存在这四个命令**的硬边界 |
| [`plugin-lifecycle.md`](reference/plugin-lifecycle.md) | `capAutoLoad` 即入口、`<Feature>Init.tcl` 壳与体之分、约定式 proc 名、`package require orPrmDesigner` 面板三步、6109 条命令表的盲区说明 |
| [`web-panel-bridge.md`](reference/web-panel-bridge.md) | 面板桥官方实现：服务端 `methodLabel=executeTcl` 直接 `eval`、页面侧 `orPrmConnector(widgetId, tcl)`、Tcl 侧 `webpanel::exec` / `nativeCall`、白名单分派骨架 |
| [`host-panel-api.md`](reference/host-panel-api.md) | 面板 API 全景：240 个命名空间 / 3,126 个方法；`OrEntry<Feature>` 的 `pStrClientId` 契约与四类方法；`::capObjectAlignment::` 120 个对齐/分布方法（含 `ConvertDocToUser` 单位换算）；`orPrmServerPrimary` 的 `(commandName, argsList)` RPC 形态 |
| [`symbol-editor-api.md`](reference/symbol-editor-api.md) | 符号编辑器 59 个方法：**`GetPackageXmL` → 改 XML → `savePackageData` 往返**（改已有封装的捷径）、12 个 `OnClickPlace*`、`RunCommand/OnAppCommand/setNotifyCommands` 命令通道、`orjson` 打包协议、与 Dbo 建符号的取舍表 |
| [`orjson-usage.md`](reference/orjson-usage.md) | `orjson_*` 64 命令速查：构造/解析/序列化/转换/结构操作分组、官方调用形态、五个配方（建对象/取值/遍历/大小写不敏感/Base64）、五个坑（`get` 返回节点必须 `as_*` 等） |
| [`host-capability-map.md`](reference/host-capability-map.md) | 宿主家族地图：`CorSimSrvr`/`CPMgt`/`DBXMLWriter`/`orSysObjectsManager`/`CIS*`/`CVariant`/`orjson`/`CNewBOm` 的数量与用途、掌握度标注、`DboTclBom_*` 导出 vs `CNewBOm_*` 操作的关键区分 |
| [`host-api.md`](reference/host-api.md) | 早期整理的宿主命令概览：菜单、控制条、放置、文档命令、`executeTcl` 桥 |

### 15.3 版本、覆盖面与方法学

| 文件 | 里面有什么 |
| --- | --- |
| [`version-matrix.md`](reference/version-matrix.md) | 16.6（Tcl 8.4.15/x86 + `tools\capture\orDb_Dll_Tcl.dll`，4,962 命令）、17.2（8.6.0/x64，6,022）、17.4（8.6.5/x64，6,109）实测对照；族级增量（如 `DboTclBom_*` 17.x 才有）；**两版行为实测**（`MarkAllLibForSave` 两版都必须、`GetPoint` 形态一致）；`capPdfUtil` 位置差异；别把 System Capture 的文档当 OrCAD 规范 |
| [`coverage.md`](reference/coverage.md) | 覆盖面盘点：9,832 条 vs 文档提及率 69.7%；未覆盖家族分三层（离线可挖 / 需真机 / 绑定层不必挖）；收尾顺序建议 |
| [`probing-api-gaps.md`](reference/probing-api-gaps.md) | 自己补 API 空白：类型错误文本反推参数（`arg N of type 'T'`）、临时对象当 `self` 逐级逼近、`DboState` 报错的真实语义（`Message` 是 setter、`Code` 常为 0、有的直接抛异常）、**为什么宿主面只能在进程内探** + `cap2xml` 等 CLI 旁路 |
| [`allegro-3d-and-models.md`](reference/allegro-3d-and-models.md) | 封装↔3D 绑定：`axlStepSet/axlStepGet` 读回校验（容差 1e-4）、`PACKAGE_HEIGHT_MAX` 属性、清单设计（文件/几何/模型三重哈希 + `height_source`）、5 条反模式 |

### 15.4 数据文件（查阅型，别通读）

| 文件 | 规模 | 内容 |
| --- | --- | --- |
| [`signatures-17.4.csv`](reference/signatures-17.4.csv) · [`.tsv`](reference/signatures-17.4.tsv) | 3.9k 行 / 350–433 KB | 参数签名机读版 |
| [`dbo-commands-17.4.csv`](reference/dbo-commands-17.4.csv) · [`dbo-commands-16.6.csv`](reference/dbo-commands-16.6.csv) | 6.1k / 5.0k 行 | 类·方法·种类·命令名 |
| [`commands-17.4.txt`](reference/commands-17.4.txt) · [`-17.2`](reference/commands-17.2.txt) · [`-16.6`](reference/commands-16.6.txt) | 6.1k / 6.0k / 5.0k 行 | 各版本命令全量清单（一行一条） |
| [`constants-17.4.txt`](reference/constants-17.4.txt) | 437 行 | `name=value` 形式的宿主常量 |

### 15.5 脚本（`scripts/`）

| 脚本 | 用途 |
| --- | --- |
| [`dump-dbo-api.tcl`](scripts/dump-dbo-api.tcl) | 枚举某套安装的 Dbo 命令面（换机器/换版本时重跑） |
| [`dump-dbo-signatures.tcl`](scripts/dump-dbo-signatures.tcl) | 重新导出参数签名（零参调用法，含 `Wrong number of arguments` 解析） |
| [`dump-constants.tcl`](scripts/dump-constants.tcl) | 把宿主预置全局常量（对象类型/值枚举/迭代位）导成 `name=value` |
| [`probe-calling-form.tcl`](scripts/probe-calling-form.tcl) | 验证调用形态：对象式 vs 全局式、对象命名、类型码 |
| [`flatnet-index.mjs`](scripts/flatnet-index.mjs) | Node（无依赖）：读取 `GetDesignFlatNetNameInJSON` 输出（自动修 trailing comma），建「展平网络 → 页」索引 JSON；打印跨页 top 网络。HSD 实测 435 net / 17 页 / 3109 wire |
| [`debug-olb.tcl`](scripts/debug-olb.tcl) | 单库诊断：打开是否成功、Package 迭代器为什么为空 |
| [`export-host-commands.tcl`](scripts/export-host-commands.tcl) | **在 Capture 里跑**：导出宿主命令面（commands/procs/namespaces/packages/env + 零参 arity 探测），支持 `--probe-place` / `--probe-pdf` / `--probe-bom` / `--deep` / `--no-probe` |

### 15.6 示例（`examples/`）

| 示例 | 场景 | 验证状态 |
| --- | --- | --- |
| [`batch-olb-index.tcl`](examples/batch-olb-index.tcl) | headless：OLB → TSV（Package/Symbol/Part/Pin 全量） | 对真实库验证（1200 封装 / 9492 行） |
| [`build-symbol.tcl`](examples/build-symbol.tcl) | headless：从零建符号（Package/Cell/Part/Device + 管脚 + 显示属性），保存后回读校验 | 验证（写 4 管脚读回 4） |
| [`stream-olb.tcl`](examples/stream-olb.tcl) | headless：OLB → JSON（封装/器件/管脚），字段风格对齐官方 streamer | 验证（含 Cadence 自带库） |
| [`hier-tree.tcl`](examples/hier-tree.tcl) | headless：`.dsn` → 层级 JSON（occurrence 树 + 分支页/器件数/类型直方图），`--html` 出折叠树 | 验证（平面 32 节点 / 层级 441 节点） |
| [`page-stream.tcl`](examples/page-stream.tcl) | headless：单页 → JSON（器件/导线折点/端口 + extent），`--html` 出 SVG 线框 | 验证（31 器件 / 158 导线） |
| [`net-page-index.tcl`](examples/net-page-index.tcl) | headless：`GetDesignFlatNetNameInJSON` → 修复 trailing comma → 写合法 JSON（配 `scripts/flatnet-index.mjs` 用） | 验证（HSD 223,199 字符 / 27 处逗号 / 17 页） |
| [`net-pin-index.tcl`](examples/net-pin-index.tcl) | headless：每个展平网络 → 全部引脚 `{ref,name,num,path,canon}`（ref 取 path 倒数第二段）（`NewPortOccurrencesIter`；canon 用 `GetCanonicalName 1`，与 DBQuery 的 key 一致） | 验证（HSD 458 net / 2,572 pin / 347 KB JSON；PS15 19 / 103） |
| [`design-browser.tcl`](examples/design-browser.tcl) | headless：一条命令出自包含 HTML 浏览器（层级树 + 逐页 SVG + 网络配色 + 缩放/拖拽 + 点器件看管脚）；**网络着色用展平名** `w.f`（`GetDesignFlatNetNameInJSON` 建 wire ID→FlatNetName 表，跨页同名网络同色，总线回退本页名） | 验证（3 个真实设计；HSD_FPGA 3,861 wire / 17 页 / 3,729 个 wire ID 映射） |
| [`safe-edit-prop.tcl`](examples/safe-edit-prop.tcl) | 进程内：批量改属性，前值校验 + 逆序回滚（8.4 兼容） | 逻辑在 headless 桩验 |
| [`bulk-edit-csv.tcl`](examples/bulk-edit-csv.tcl) | 进程内：CSV 驱动批量改属性，`-commit` 才落盘 | 桩验 |
| [`align-objects.tcl`](examples/align-objects.tcl) | 进程内：对齐/等距分布（包围盒 + `SetLocation`，dry-run 先看计划） | 桩验 |
| [`place-from-csv.tcl`](examples/place-from-csv.tcl) | **Capture 内**：CSV 驱动批量放置 11 类对象（wire/alias/offpage/port/power/ground/junction/noconnect/part/partsel/block） | 桩验（参数顺序与实测签名一致）；真机待验 |
| [`export-pdf.tcl`](examples/export-pdf.tcl) | **Capture 内**：导出 PDF（选项逐个回读、`CapPdfPrint` 后按文件判定、`--dry-run` 出诊断） | 真机跑到"PS 为 0 字节"阶段，缺 Ghostscript |
| [`probe-design.tcl`](examples/probe-design.tcl) | 进程内：设计/页/实例/选中体检（只读） | 已验证 |
| [`plugin-skeleton.tcl`](examples/plugin-skeleton.tcl) | 进程内：菜单 + 控制条 + 本地网页 + `executeTcl` 白名单入口骨架 | 骨架，未在真机跑 |

### 15.7 按目标选入口

- **只改属性**：§4.2 + §6 + [`safe-edit-prop.tcl`](examples/safe-edit-prop.tcl) / [`bulk-edit-csv.tcl`](examples/bulk-edit-csv.tcl)
- **写插件**：§10 + [`host-actions.md`](reference/host-actions.md) + [`plugin-lifecycle.md`](reference/plugin-lifecycle.md) + [`host-event-hooks.md`](reference/host-event-hooks.md) + [`web-panel-bridge.md`](reference/web-panel-bridge.md) + [`plugin-skeleton.tcl`](examples/plugin-skeleton.tcl)
- **符号库**：[`official-symbol-builder.md`](reference/official-symbol-builder.md)（新建）+ [`symbol-editor-api.md`](reference/symbol-editor-api.md)（改旧）+ [`build-symbol.tcl`](examples/build-symbol.tcl)
- **放置/连线**：[`host-place-api.md`](reference/host-place-api.md) + [`place-from-csv.tcl`](examples/place-from-csv.tcl)
- **PDF/导出**：[`host-pdf-api.md`](reference/host-pdf-api.md) + [`export-pdf.tcl`](examples/export-pdf.tcl)
- **BOM/变体**：[`dbo-advanced.md`](reference/dbo-advanced.md) §10 + [`host-capability-map.md`](reference/host-capability-map.md) §3
- **离线预览/索引**：[`hier-tree.tcl`](examples/hier-tree.tcl) + [`page-stream.tcl`](examples/page-stream.tcl) + [`stream-olb.tcl`](examples/stream-olb.tcl) + [`design-browser.tcl`](examples/design-browser.tcl)
- **自己继续挖 API**：[`probing-api-gaps.md`](reference/probing-api-gaps.md) + [`coverage.md`](reference/coverage.md) + [`export-host-commands.tcl`](scripts/export-host-commands.tcl)
