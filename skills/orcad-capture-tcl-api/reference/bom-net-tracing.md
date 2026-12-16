# BOM 与网络追踪 API（实测，17.4 x64 headless）

本文覆盖两块：`DboTclBom_*`（BOM 选项与 BOM JSON）和跨页网络追踪（`DboFlatNet` / `DboNet` / `DboWire` / `DboTclUtils_GetDesignFlatNetNameInJSON` / `DboDBQuery`）。全部在 17.4 x64 + `orDb_Dll_Tcl64.dll` 上用 PS15 与 HSD_FPGA 两个官方样例实测；崩溃点单独标出。

## 1. BOM

### 1.1 `DboTclBom_GetBOMOptionsJSON $design`

返回完整 JSON（PS15 上 5,169 字节），顶层四个键：

| 键 | 内容 |
| --- | --- |
| `DesignName` | 设计名 |
| `SelectionProps` | 52 个可选属性：`{"PropName","PropDispName","PropType","PropSource"}`，如 `ALT_SYMBOLS` / `AREA` / `Availability` / `BQR_PartNum` / `CLASS` / `CURRENT` / `Datasheet` / `DIST`…（多数 `PropSource":"CIS"`） |
| `OutPutFormatProps` | **5 个输出字段**：`Part Reference`(SCH,CIS)、`Quantity`(BOM,CIS)、`Part_Number`(SCH,CIS)、`Manufacturer`(SCH,CIS)、`Description`(INTDP,Internet) |
| `Options` | `{}`（PS15 上为空对象） |

`SelectionProps` / `OutPutFormatProps` 里的 `PropName` 就是拼 BOM 输入 JSON 的候选字段名。`PropSource` 取值见 `CIS` / `SCH` / `BOM` / `INTDP` / `Internet`。

### 1.2 `DboTclBom_GetBOMJSON $design $inputJSON`

- 入参第 2 个是 **`pInputJSON`**，实测**只能传 `"{}"`**（纯字符串，等价于空选项）。
- `"{}"` 在 PS15 上返回 405 字节 JSON：

```json
{"metadata":{"date":" December 16, 2026","time":"22:51:56","Title":"High-Speed FPGA PCB",
 "Page Modify Date":"Thursday, April 30, 2015","Doc":"<Doc>","RevCode":"1.0",
 "OrgName":"Cadence Design Systems"},
 "tableHeader":{"outputFormat":[],"keyProp":[]},
 "tableData":[{"index":1,"key":"!!","quantity":31,"partData":[{},{}, …共 31 个空对象]}]}
```

- 空选项时所有 31 个器件挤在同一个 key `"!!"` 桶里，`partData` 元素是空对象；`tableHeader.outputFormat`/`keyProp` 都是空数组，**说明输出列由输入 JSON 决定**。
- **★ 危险：入参只要带 key 就崩**。逐个在独立 tclsh 子进程里实测的边界：

  | 入参 | 结果 |
  | --- | --- |
  | `{}` | 正常，返回 404 B 默认 BOM JSON |
  | `{ }`（带空格） | 正常 |
  | `[]` | 正常，与 `{}` 同样返回默认输出 |
  | `{"a":1}` | **崩溃** 0xC0000005 |
  | `{"outputFormat":[]}` | **崩溃** |
  | `{"keyProp":[]}` | **崩溃** |
  | `{"outputFormat":["Part Reference"],"keyProp":[]}` | **崩溃** |
  | `{"outputFormat":[{"PropName":"Part Reference"}],"keyProp":[]}` | **崩溃** |
  | `{"outputFormat":[{"PropName":"Part Reference","PropDispName":"Part Reference","PropType":"SCH","PropSource":"CIS"}],"keyProp":[]}` | **崩溃** |
  | 把 `GetBOMOptionsJSON` 整份回灌（`DesignName`/`SelectionProps`/`OutPutFormatProps`/`Options`） | **崩溃** |

  即：**任何带字段的 JSON 对象都崩**，连 `{"a":1}` 都崩，说明不是"字段名猜错"——更像 headless 下走 BOM 格式化路径时依赖了 GUI/活动上下文，**非空入参只能在 Capture 图形界面内试**。
- **旁路 `DboTclBom_GetBOMJSON1 $design $json`**：实测 11 种输入（`{}`、`[]`、`{"a":1}`、`{"outputFormat":[]}`、对象/数组/全量 options 等）**全都不崩，但也全返回空 `std::string`**（len=0）。可安全调用，headless 无产出。
- **GUI 内也试过了（2026-12-16，`capAutoLoad` 自动加载钩子）**：在 `Capture.exe` 里（自建 `DboTclHelper_sCreateSession` + `$sess GetDesign`）重跑同一调用——`{}` 正常返回 405 B（与 headless 一致），但 `{"outputFormat":[],"keyProp":[]}`、小写 `outputformat/keyprop`、对象数组（带/不带 `PropDispName`/`PropType`/`PropSource`）、两个键都填对象的写法等 **6 种非空结构全在调用瞬间崩**（Capture 进程退出）。所以在这台 17.4.2019033 安装上，**BOM JSON 非空入参无论 headless 还是 GUI 都崩溃**，判定为不可用；需要 BOM 就用 `capGenerateBOM.tcl` 那套 Dbo 遍历。临时 autoload 文件已删除，无残留。

### 1.3 官方自己怎么写 BOM：`capCustomSamples/capGenerateBOM.tcl`（483 行）

官方没有用 `DboTclBom_*` 做 BOM，而是**纯 Dbo 遍历 + 分组**（`::capGenerateBOMUtil::`）。可直接抄的关键点：

- **取属性值要考虑 variant**（`getPropertyValue`）：
  - `$pInstOcc IsVariantPropMapEmpty` → 0 表示该 occurrence 有 variant 覆盖；
  - 有覆盖就 `$pInstOcc GetVariantProp $lPropName $lPropValue`（返回 1 找到），否则看 `$lPartInst` 的 `IsVariantPropMapEmpty` → `GetVariantProp`；
  - 都没有才 `$pInstOcc GetEffectivePropStringValue $lPropName $lPropValue`；
  - 值等于 `$pDesign GetCISNotStuffedString` 时视为"不贴装"，不取值。
- **取位号**：`$pInstOcc GetReference $lName`（`lName` 是 CString 出参，返回 DboState）。
- **取料号**：属性 `"Part Number"`；**取 Prep**：属性 `"Prep"`。
- **层级递归**：
  ```tcl
  set lRootOcc [$pDesign GetRootOccurrence $st]
  proc capEnumerateInstOccurrence {pDesign pInstOcc} {
    set iter [$pInstOcc NewChildrenIter $st $::IterDefs_INSTS]
    $iter Sort $st
    set child [$iter NextOccurrence $st]
    while {$child ne "NULL"} {
      set inst [DboOccurrenceToDboInstOccurrence $child]   ;# DboOccurrence -> DboInstOccurrence
      if {[$inst IsPrimitive $st] == 1} { ... 记录这一行 ... }
      capEnumerateInstOccurrence $pDesign $inst            ;# 递归
      set child [$iter NextOccurrence $st]
    }
    delete_DboOccurrenceChildrenIter $iter
  }
  ```
- 分组/排序：按料号聚合，同一料号下位号列表 `lsort -dictionary`，组间按"最低位号"排序；输出 summary + refdes 两个文件。

这段脚本是**官方认可的 BOM 写法参考**，比 `DboTclBom_GetBOMJSON` 稳（不会崩）；要自定义 BOM 列/分组照它改即可。

## 2. 网络追踪

### 2.1 一次拿全"wire → 展平网络名"：`DboTclUtils_GetDesignFlatNetNameInJSON $design`

- **返回的是 Tcl 字符串，不是 CString 指针**（不要再套 `sGetConstCharPtr`——那会报 `No matching function`）。
- 规模：PS15 9,539 字节 / 1 页 158 条 wire；HSD_FPGA 223,199 字节 / 17 页。
- 结构（HSD_FPGA 实测）：

```text
Design.Occ.<occurrenceName>.Pages.<pageName>.Wire[ {ID, SchNetName, FlatNetName}, ... ]
```

- `Occ` 的键是层级 occurrence 名（`root`、`DDR3 On Board Memory1`、`Power Supply1`、`FPGA1`…），每个下面的 `Pages` 才是物理页；即**跨页网络靠这个 JSON 就能建立映射**：按 `FlatNetName` 分组，就能拿到一个网络在哪些 occurrence/页出现。
- **★ 缺陷：输出是坏 JSON**——尾部有 trailing comma（PS15 3 处 / HSD_FPGA 27 处，形如 `…},{"ID":"…"},]},}},}}}`）。**修复办法**（Node/Python 都行）：

```js
const fixed = raw.replace(/,(\s*[}\]])/g, '$1');   // 去掉 } 或 ] 前的逗号
const j = JSON.parse(fixed);                       // 之后可正常解析
```

  修复后 PS15 可读出 1 页 158 wire、19 个 FlatNetName；HSD 17 页全部可读。

### 2.2 页面级：`DboPage` → wire → net

```tcl
set page [$sch NewPagesIter $st] |> NextPage
set wi [$page NewWiresIter $st]
for {set w [$wi NextWire $st]} {$w ne "NULL"} {set w [$wi NextWire $st]} {
  set net [$w GetNet $st]             ;# 返回 DboNet
  set p [DboTclHelper_sMakeCString ""]
  $w GetNetName $p                    ;# wire 级网络名
  $net GetNetName $p2                 ;# net 级网络名（同名）
  set own [$net GetOwner]             ;# DboPage（本页的 net）
  $own GetName $pn                    ;# 页名，如 Top_Level
  set nwi [$net NewWiresIter $st]     ;# 本页该 net 的全部 wire（DGND: 4 条）
}
```

实测（HSD_FPGA / Top 页 / Top_Level）：`$w GetNet` 正常返回 `DboNet`；`$net GetOwner` 是 `DboPage`（名字 `Top_Level`）；`$net NewWiresIter` 数出该网络在本页的 wire 数（DGND 4、3.3V 2）。`$w GetNetName` 与 `$net GetNetName` 都能拿到名字（DGND / 3.3V）。这是**按页/按 wire 追踪**的稳定路径。

### 2.3 设计级：`DboDesign` 的 FlatNet 迭代（需要先"点火"）

```tcl
$design IsFlatDesign $st            ;# ★ 必须先调它！否则 NewFlatNetsIter 第一个 NextFlatNet 返回 NULL
$design isFlatNetsPresent           ;# PS15/HSD 返回 1
set fit [$design NewFlatNetsIter $st]
for {set fn [$fit NextFlatNet $st]} {$fn ne "NULL"} {set fn [$fit NextFlatNet $st]} {
  $fn GetName $p                    ;# 如 DDR3.RAS / DGND / 5V / 3.3V
}
```

- **点火实测**：不调 `IsFlatDesign` 时 `NextFlatNet` 直接返回 `NULL`；调了（不管 `isFlatNetsPresent`）就能迭代。HSD_FPGA 上共 **458 个 flat net**（如 `DDR3.RAS`、`N20606`、`DDR3.ODT0`、`DGND`、`5V`、`3.3V`），PS15 上也正常。
- `DboFlatNet` 常用方法：`GetName`、`GetId`、`GetIsGlobal`、`GetTopNet`、`NewNetsIter`、`NewWiresIter`、`NewNetOccurrencesIter`、`NewPortOccurrencesIter`。
- **局部可用**：`DGND` 的 `NewNetsIter` 返回 **8 个 DboNet**（对象类型号 `67`），证明一个 flat net 下多个页级 net。
- **★ 崩溃最小复现（2026-12-16，DGND → 8 个 DboNet，逐方法独立子进程）**：

  | 模式 | 每条 DboNet 上做什么 | 结果 |
  | --- | --- | --- |
  | A | 只 `NextNet` | 8 个，OK |
  | B | `GetObjectType` | 8 个都是 `67`，OK |
  | C | `GetName`（CString 出参） | 8 个全空串，OK |
  | D | `GetNetName` | **第 1 个就 0xC0000005 崩** |
  | E | `GetSchematicNet` 再 `GetObjectType` | 前 2 个返回 12 / 37，第 3 个返回野指针 `_fed3fdff00000000_p_DboSchematicNet` → 崩 |
  | F | `GetOwner` 再 `GetName` | 8 个都返回设计全路径（DSN），OK |

  结论：**踩雷的是 `GetNetName`（这个来源的 DboNet 不支持，崩）和 `GetSchematicNet`（返回垃圾指针）**；`GetName`/`GetObjectType`/`GetOwner` 安全。跨页聚合优先用 2.1 的 JSON；用迭代器只做浅层读（名字/类型/owner）。

### 2.4 `DboDBQuery`：需要 `std::string` 对象，且 headless 多为空

- 这一族的 `std::string const &` 参数**不接受纯 Tcl 字符串**，要 `DboTclHelper_sMakeStdStr [DboTclHelper_sMakeCString "…"]` 造 `std::string*` 再传。
- `DboDBQuery_sGetAllFlatNetsOfDesign $design` → 返回 `std::string*` JSON：`{"NETS":[]}`（headless 下为空，可能依赖 DB/活动设计上下文；有 CStringSet/其它重载未完全探明）。
- `DboDBQuery_sGetFlatNetJSON "a" "b"`（两个 `std::string*`）→ 返回 `{"FLATNET":[{"_xxxx_p_CString":"_yyyy_p_CString"}]}`（值成了指针名，疑参数形态不对，**别用**）。
- `DboDBQuery_sGetDesign`（`std::string*` 路径）→ headless 返回 `NULL`；`DboDBQuery_sGetCurrentTime` 零参可用。

## 2.5 按信号 / 按 wire：net 侧对象遍历（2026-12-16 实测，HSD_FPGA）

从 wire 拿到 `DboNet` 之后，N 个迭代器都能用（**都要传 `$st`，名字出参用 CString**）：

| 目的 | 调用 | HSD_FPGA 实测 |
| --- | --- | --- |
| 本页同网络的全部 wire | `$net NewWiresIter $st` → `NextWire` | DGND 4 条 / 3.3V 2 条 |
| 相连 wire 图（按 wire 追踪） | `$wire NewConnectedWiresIter $st` → `NextWire` | DGND 那条 wire 连出 4 条，全是 DGND（同一页的连通分量） |
| 网络上的引脚 | `$net NewPortInstsIter $st` → `NextPortInst` | DGND 2 个：`GetPinNumber`=20/4，`GetOwner`→对象类型 13，读属性 `Reference`=X1；`PinName` 同号（20/4）。总线 net `AD_DB[0..13]` 2 个引脚（类型 17） |
| 网络上挂的全局符号 | `$net NewGlobalsIter $st` → `NextGlobal` | DGND 1 个（对象类型 37，`GetName`=DGND；**`GetNetName` 方法不存在**——报 `Invalid method`） |
| 页间连接符（跨页） | `$net NewOffPageConnectorsIter $st $::IterDefs_ALL` → `NextOffPageConnector` | `LVDS_CLKP1` → 1 个同名 offpage；**必须带 `$::IterDefs_ALL` 标志**（官方 `capProcessDRC.tcl:81`、`capDesignUtil.tcl:420`、`capPdfUtil.tcl:418` 都是 `$page NewOffPageConnectorsIter $st $::IterDefs_ALL` 这个形态） |
| 页级 offpage 列表 | `$page NewOffPageConnectorsIter $st $::IterDefs_ALL` → `NextOffPageConnector` | FPGA_Top 3 个：LVDS_CLKP1、LVDS_CLKN1、PCIE[0..23]；DDR2_Memory 2 个；Clock 3 个；5V_Flyback 4 个（PS15 上 0 个） |
| SchematicNet 级的 offpage | `$snet NewOffPageConnectorsIter $st`（**只带 status，不带 flags**）→ `NextOffPageConnector` | LVDS_CLKP1 → 1 个；若多传 `$::IterDefs_ALL` 会报 `Wrong # args ... argument 3` |
| 网络别名 | `$net NewNetAliasesIter $st` → `NextAlias` | DGND / 总线 net 均 0（自定义别名挂别处） |

**总线（bus）net 的实测（`AD_DB[0..13]`，HSD_FPGA Top_Level）**

- `$wire GetNet $st` → DboNet **对象类型 53**；`IsBundleObject`=0、`HasBundleConnection`=0（两者都不是"是总线"的判据）。
- `GetName` 返回空串；**`GetNetName` 返回 `AD_DB[0..13]`**（总线名也只从 `GetNetName` 取）。
- `GetSchematicNet` → DboSchematicNet（类型 **73**），`GetName` = `AD_DB[0..13]`，`GetLocalNetName` = **`AD_DB[0..13]_2107786`**（总线有局部后缀）。
- `$snet GetBusNets` 返回 `_xxx_p_DboPtrArray`——**这是裸指针，Tcl 里没有任何 `DboPtrArray_*` 命令**（`info commands *Array*` 里不存在），不可迭代。
- `$snet NewNetsIter $st` → `NextNet` 只给出 **1 个**成员（netname 仍是 `AD_DB[0..13]`，type 53）——**总线成员不能靠 NewNetsIter 展开**。
- 结论：**总线只能按名称字符串（带 `[..]`）区分**，成员展开在 headless 下拿不到；跨页总线追踪只能看 `GetDesignFlatNetNameInJSON` 里的 `SchNetName`（总线 wire 没有 `FlatNetName`）。

**按名称/ID 找 flat net 的 API 都不通**

- `$design GetFlatNetfrmName <CString>` 对 DGND / 5V / 3.3V / AD_DB[0..13] 全返回 `NULL`。
- `$design GetFlatNetfrmId 80` 返回 `NULL`；`$design GetFlatNetNamefrmId 80` 返回一个 `CString*` 但读出来是空串。
- 所以找 flat net 只能 `NewFlatNetsIter` 全量遍历（先 `IsFlatDesign $st` 点火）。

## 2.6 跨页案例验证：`LVDS_CLKP1`（HSD_FPGA，2026-12-16）

`GetDesignFlatNetNameInJSON` 索引里 `LVDS_CLKP1` 出现在 3 页：`FPGA1/FPGA_Top`(1 wire)、`FPGA1/Clock`(3)、`FPGA1/FPGA/U400_5vfx30tff665A`(1)。逐页用对象 API 复核：

| 页 | `NewPortInstsIter` | `NewOffPageConnectorsIter $st $::IterDefs_ALL` | `NewPortsIter` |
| --- | --- | --- | --- |
| `U400_5vfx30tff665A` | 1 个：`U801.R15` | 0 | **1 个：`LVDS_CLKP1`**（层级端口符号） |
| `FPGA_Top` | 1 个：`FPGA.`（层级块引脚，PinNumber 为空） | 1 个：`LVDS_CLKP1` | 0 |
| `Clock` | 2 个：`R814.2`、`R807.2` | 1 个：`LVDS_CLKP1` | 0 |

结论：

- `$net NewPortsIter $st` → `NextPort` → `GetName` 给的是**层级端口（port）**，只存在于有端口符号的那页（U400 页）；
- `NewPortInstsIter` 的集合**同时包含普通器件引脚和层级块引脚**（`FPGA.` 这种 PinNumber 为空）——遍历时不能假设 `GetPinNumber` 非空；
- JSON 的 `FlatNetName` 聚合（3 页）与对象级 offpage / port 证据**完全吻合**，路 A 可当跨页连通图用。

## 2.7 展平网络 → 引脚（`DboFlatNet::NewPortOccurrencesIter`）：跨页 pin 清单（2026-12-16）

前面 2.5 的 net 迭代只能在单页 `DboNet` 上拿本页引脚；要**一次拿整个展平网络在所有页上的引脚**，用 `DboFlatNet` 的 PortOccurrence 迭代（先 `IsFlatDesign` 点火、`NewFlatNetsIter` 找到目标）：

```tcl
$design IsFlatDesign $st
set fit [$design NewFlatNetsIter $st]
# ... NextFlatNet $st -> GetName 找到 DGND ...
set it [$dn NewPortOccurrencesIter $st]
while {[set po [$it NextPortOccurrence $st]] ne "NULL"} {
    $po GetPinName   $pn       ;# 引脚名
    $po GetPinNumber $num      ;# 引脚号
    $po GetRefPathName $rp     ;# 路径式引用，如 X1/20、FPGA_PWM1/U50/PGND1
}
```

HSD_FPGA 实测（DGND 展平网络，**371 个 port occurrence**）：

| 序号 | PinName | PinNumber | GetRefPathName |
| --- | --- | --- | --- |
| 1 | 20 | 20 | `X1/20` |
| 2 | 4 | 4 | `X1/4` |
| 3 | PGND1 | 14 | `FPGA_PWM1/U50/PGND1` |
| 4 | m | 2 | `FPGA_PWM1/C63/m` |
| 5 | PGND2 | 15 | `FPGA_PWM1/U50/PGND2` |
| 6 | PGND1 | 14 | `FPGA_PWM1/U52/PGND1` |

- 引脚号与**层级路径**都在 `GetRefPathName` 里（形如 `<OccPath>/<Ref>/<Pin>`），比 `NewPortInstsIter` 的单页结果全得多。
- `DboFlatNet::NewNetOccurrencesIter` 要 **零参**（传入 `$st` 报 `Wrong # args ... argument 2`）；拿到迭代器后 `NextNetOccurrence $st` 返回 `DboNet`（对象类型 67，DGND 前 6 个都是 67）。
- 这个接口把"flat net ↔ pin"的交叉索引补全了（配 `DboDBQuery_sGetAllPinsOfDesign` 的 canonical 路径→`Ref.Pin` 一起用）。
- `$po GetCanonicalName $bVHDL`：`0` 给混合大小写 `@X.Top(sch_1):ins1103781:\20\`；**`1` 给全小写 `@x.top(sch_1):ins1103781:\20\`，与 `DboDBQuery_sGetAllPinsOfDesign` 的 canonical key 完全一致**（同 pin 可交叉索引：`@x.top(sch_1):ins1103781:\20\` ↔ `X1.20`）。`GetPathName` 返回 `X1/20`。
- 样例脚本：`examples/net-pin-index.tcl <dbo-dll> <dsn> <out.json>` → 每个展平网络列出全部引脚 `{name,num,path,canon}`；HSD 实测 458 net / 2,572 pin（347 KB JSON），PS15 19 net / 103 pin。

## 3. 配方：跨页网络追踪两条路

**路 A（推荐，稳）— JSON 路由**

```js
// 1. Tcl 侧：set raw [DboTclUtils_GetDesignFlatNetNameInJSON $design] ; 写到文件（UTF-8）
// 2. 修复 trailing comma 后 JSON.parse
// 3. 建索引：flatNet -> [{occ, page, wireID, schNetName}]
// 4. 要"某网络经过哪些页"：按 FlatNetName 聚合即可；wire 级细节看 ID/SchNetName。
```

**路 B（按页/按 wire 走对象，适合单点查询）**

```tcl
# 页 → wire → net → 本页同名 net 的所有 wire
$page NewWiresIter $st → NextWire → $w GetNet $st → $net NewWiresIter $st
# net 所属页：$net GetOwner → DboPage → GetName
# 展平名：$wire GetNetName / JSON 里的 FlatNetName
```

**要点**：`$design IsFlatDesign $st` 是 flat net 迭代器的开关；`GetDesignFlatNetNameInJSON` 返回裸字符串且有 trailing comma；`DboTclBom_GetBOMJSON` 只认 `"{}"`，别手拼输入。

**样例脚本已接入跨页网络名**：`examples/design-browser.tcl` 现在会调用 `GetDesignFlatNetNameInJSON` 建 `wire ID -> FlatNetName` 表（写入每根 wire 的 `f` 字段），HTML 里网络着色/图例/跨页统计都用展平名——同名的跨页网络同色，总线 wire 无 `FlatNetName` 时回退本页网名。用法不变：`tclsh design-browser.tcl <dbo-dll> <design.dsn> <out.html> [--olb ...]`。

## 3.5 索引脚本（已随 skill 提供）

- `examples/net-page-index.tcl <dbo-dll> <dsn> <out-fixed.json>`：headless 调 `GetDesignFlatNetNameInJSON`，用 `regsub -all` 把 `,]`/`,}` 的逗号去掉，写合法 JSON。实测 HSD：raw 223,199 字符 / trailingCommas=27 / 17 页 / 3,861 wire 条目。
- `scripts/flatnet-index.mjs <out-fixed.json> [index.json]`：建「展平网络 → 页」索引（`nets.<FlatNetName>.pages[{occ,page,wires,schNets}]`）。实测 HSD：435 个 flat net、17 页、3,109 条带 `FlatNetName` 的 wire；跨页 top：**DGND 10 页 735 wire**、1.5V 5 页 178、5V 5 页 91、3.3V 5 页 32、0.9VREF 5 页 22。
- **总线坑**：JSON 共 3,861 条 wire 条目，其中 **752 条只有 `SchNetName`、没有 `FlatNetName`**——全是总线（`AD_DB[0..13]`、`DDR2[0..71]`、`DDR3[0..54]` 这类）。按 `FlatNetName` 聚合的索引会跳过它们，总线要另按 `SchNetName` 处理。

## 4. 未解决

- `DboTclBom_GetBOMJSON` 的**非空输入**：headless 下任何带 key 的 JSON 都崩（连 `{"a":1}` 都崩），只有 `{}` / `{ }` / `[]` 可用；正确结构只能在 Capture GUI 内试。
- `DboTclBom_GetBOMJSON1`：11 种输入都不崩，但 headless 全返回空 `std::string`（原因未知，可能同上依赖 GUI）。
- `DboFlatNetNetsIter` 的 DboNet 为什么 `GetNetName` 崩 / `GetSchematicNet` 返回野指针（已缩到这两个方法，根因未明）。
- `DboDBQuery_sGetAllFlatNetsOfDesign` 为何 `{"NETS":[]}`（是否要 GUI/数据库上下文）。
- `DboFlatNet_NewWiresIter` / `NewNetOccurrencesIter` 的完整行为未逐一测（避免再触发崩）。
- 总线（无 `FlatNetName`）的跨页追踪路径未测。
