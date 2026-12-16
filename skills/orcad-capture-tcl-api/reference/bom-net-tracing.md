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
- **★ 危险：手拼非空入参会让 tclsh 以 `-1073741819`（0xC0000005）直接崩**。实测 `{"outputFormat":["Part Reference","Quantity"],"keyProp":[]}` 崩溃；即便传纯字符串也一样。正确结构要从 `GetBOMOptionsJSON` 的 `OutPutFormatProps` / `SelectionProps` 推（推测每项应是 `{"PropName":"…"}` 之类的对象数组而非字符串数组——**未验证**；务必在一次性子进程里试，别在长会话里试）。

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
- **★ 不稳定**：对这些从 `DboFlatNetNetsIter` 拿到的 `DboNet` 再调 `GetSchematicNet`/`GetNetName` 等，**多次实测在 headless 下触发 0xC0000005 崩溃**（有时第 1 个就崩）。所以跨页聚合**优先用 2.1 的 JSON**；要用迭代器就一次只取名字，别深挖。

### 2.4 `DboDBQuery`：需要 `std::string` 对象，且 headless 多为空

- 这一族的 `std::string const &` 参数**不接受纯 Tcl 字符串**，要 `DboTclHelper_sMakeStdStr [DboTclHelper_sMakeCString "…"]` 造 `std::string*` 再传。
- `DboDBQuery_sGetAllFlatNetsOfDesign $design` → 返回 `std::string*` JSON：`{"NETS":[]}`（headless 下为空，可能依赖 DB/活动设计上下文；有 CStringSet/其它重载未完全探明）。
- `DboDBQuery_sGetFlatNetJSON "a" "b"`（两个 `std::string*`）→ 返回 `{"FLATNET":[{"_xxxx_p_CString":"_yyyy_p_CString"}]}`（值成了指针名，疑参数形态不对，**别用**）。
- `DboDBQuery_sGetDesign`（`std::string*` 路径）→ headless 返回 `NULL`；`DboDBQuery_sGetCurrentTime` 零参可用。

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

## 4. 未解决

- `DboTclBom_GetBOMJSON` 的**非空输入 JSON 正确结构**（只能从 `GetBOMOptionsJSON` 的 `OutPutFormatProps` 猜；手拼会崩）。
- `DboFlatNetNetsIter` 出来的 DboNet 上再调方法为什么崩（可能是迭代器生命周期/临时对象；未定位到最小复现）。
- `DboDBQuery_sGetAllFlatNetsOfDesign` 为何 `{"NETS":[]}`（是否要 GUI/数据库上下文）。
- `DboFlatNet_NewWiresIter` / `NewNetOccurrencesIter` 的完整行为未逐一测（避免再触发崩）。
