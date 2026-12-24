# 页面 / 原理图查询杂项（实测，17.4 headless，PS15）

## 1. 页对象计数：`$page GetWireCount $st`

```tcl
$page GetWireCount $st      ;# PS15 PAGE1 -> 158
```

同族还有个 `GetPartInstCount/GetBusEntryCount/GetPortCount/GetGlobalCount/GetOffPageConnectorCount/GetCommentGraphicCount/...`（在 `GetObjectType` 的 DboPage 方法报错列表里能看到全集）。实测只验了 `GetWireCount` = 158（与 `NewWiresIter` 数出来一致）。

## 2. `DboSchematicPageNamesIter`：第二次 `NextName` 会崩

```tcl
set it [$sch NewPageNamesIter $st]     ;# DboSchematicPageNamesIter
set nm [$it NextName $st]              ;# 第 1 次：返回**纯字符串**（不加引号），如 "PAGE1" / "Top_Level"
# set nm2 [$it NextName $st]           ;# ★ 第 2 次：tclsh 0xC0000005 崩（PS15 与 17 页的 HSD 均实测）
```

- `NextName` 的返回值不是 `CString*`（不要再套 `sGetConstCharPtr`），第 1 次拿到字符串、**第 2 次即崩**；
- 列页名请改用 `$sch NewPagesIter $st` → `NextPage $st` → `GetName`（稳）。

## 3. `DboSchematic_GetLowestPageNumberFromDboNets $snet`

```tcl
set net [$wire GetNet $st]
set snet [$net GetSchematicNet]                 ;# DboSchematicNet*
set pn [$sch GetLowestPageNumberFromDboNets $snet]   ;# PS15: 0
```

PS15 只有 1 页，返回 0（推测 0 基页号）。多页设计未测。

## 4. `DboPage_IsValidNetName`：全局函数、不是页对象方法

```tcl
DboPage_IsValidNetName "N649924"          ;# TypeError: argument 1 of type 'CString &'
DboPage_IsValidNetName [DboTclHelper_sMakeCString "N649924"]   ;# -> 1
```

- 这是**全局命令**（`$page IsValidNetName ...` 会报 `Invalid method`），参数是 `CString&`（要 `sMakeCString`）；
- 实测对 `"N649924"`、`"5V"`、`"A B"`、`"A/B"`、`""` 全部返回 **1** —— 看上去不像"名称是否合法"的布尔判定（或它对任何输入都成功返回 1），**不能拿来校验网络名**。

## 5. Occurrence 的几个取名字段（PS15, R701）

| 调用 | 返回 |
| --- | --- |
| `$occ GetReference $out` | `R701` |
| `$occ GetReferenceDesignator $out` | `R701` |
| `$occ GetPartInstNameForCanonicalPath $out` | `INS649982`（partinst 的内部名） |
| `$occ GetPathName` | `R701` |

（要拿 occurrence 的其它字段，结合 [`bom-net-tracing.md`](bom-net-tracing.md) 的 `GetRefPathName` 与 `GetCanonicalName 1`。）

## 6. 页面尺寸 getter/setter 与 TitleBlock（2026-12-17 实测，PS15）

**getter（无参，直接返回数值）**：

| 调用 | PS15 值 |
| --- | --- |
| `$page GetPageWidth` | `16500` |
| `$page GetPageHeight` | `11700` |
| `$page GetPinToPin` | `100` |
| `$page GetDocUnitsPerInch` | `100.0` |
| `$page GetPinToPinScaleFactor` | `1.0` |
| `$page GetSize $st` | 返回 `CSize*`（`DboTclHelper_sGetCSizeX/Y` 读出 16500 / 11700） |
| `$page GetSizeName $outCString` | 返回 DboState*，`out` = `Custom` |
| `$page GetPageSizeInfo ...` | 需要 **4 个参数**（`nPageWidth nPageHeight nPinToPin bIsMetric`）；零参报 `Wrong number of arguments ... argument 2` |

**setter**：

```tcl
$page SetPageWidth 20000
$page SetPageHeight 15000
$page GetPageWidth   ;# -> 20000（同会话立即生效）
$page GetPageHeight  ;# -> 15000
$page MarkModified   ;# DboState，OK=1
```

**TitleBlock**：`$page GetTitleBlock 0 $st` 与 `$page GetTitleBlock 1 $st` 在 PS15 上都返回 `NULL`（该样本没有 title block 对象；`id` 与 `$st` 都要给）。`DboDesign_MarkModified` 需要 `pOccurrence` 参数（零参/单参报 `Wrong # args ... argument 2`）。

**★ 保存回读警告（headless 17.4 实测）**：

```tcl
$page SetPageWidth 20000
$page SetPageHeight 15000
set s [$sess SaveDesign $design]   ;# OK=1
# 重新打开后发现：GetPageWidth/GetPageHeight 仍是 16500/11700
```

- 同样地，`$pi SetEffectivePropStringValue "Value" CHANGED_999` + `SaveDesign`（OK=1、文件 201728→202240 字节、在文件字节里能搜到 `CHANGED_999`）后，**重新打开设计读 `GetEffectivePropStringValue "Value"` 仍是旧值 `470k`**（遍历全部 31 个 partinst 也找不到 CHANGED_999）；
- 结论：**headless 下 `SaveDesign` 虽然返回 OK 且文件确实被写，但重新打开 `GetDesign` 不能看到本会话里的属性/页面尺寸改动**（能力未定/回读不可靠）。要验证保存结果，请在 Capture GUI 里重新打开，或不要依赖 headless 的保存回读。

## 7. 页面计数/属性 getter 批量实测 + Schematic 级迭代器（2026-12-17）

### 7.1 `DboPage` getter 一览（PS15 PAGE1，参数形式已逐个确认）

| 调用 | 值/行为 |
| --- | --- |
| `$page GetPageNumber $st` | `2`（注意不是 1） |
| `$page GetBusEntryCount $st` | `0` |
| `$page GetCommentGraphicCount $st` | `4` |
| `$page GetGlobalCount $st` | `18` |
| `$page GetOffPageConnectorCount $st` | `0` |
| `$page GetPortCount $st` | `6` |
| `$page GetWireCount $st` | `158` |
| `$page GetBorderDisplayed/Printed $st` | 1 / 1 |
| `$page GetGridRefDisplayed/Printed $st` | 1 / 1 |
| `$page GetTitleBlockDisplayed/Printed $st` | 1 / 1 |
| `$page GetANSIGridRefs $st` | `1` |
| `$page GetLabelColor $st` | `48` |
| `$page GetPartInstCount`（带 `$st` 也可） | `31` |
| `$page GetDocUnits` | 零参，返回 `_…_p_CSize`（带 `$st` → `No matching function`） |
| `$page GetWiresList` | 返回 `_…_p_DboPtrArray` —— **裸指针，无 Tcl 访问器**，读不了 |
| `$page GetTransactionCount` | 零参（带 `$st` → `Wrong # args ... argument 2`） |
| `$page GetLabelFont $lf` | 出参 LOGFONT*（`sMakeLOGFONT`），返回 DboState |

### 7.2 `DboSchematic` 级迭代器（HSD_FPGA 的 `Top` 原理图实测）

| 调用 | 实测 |
| --- | --- |
| `$sch GetName $out` | `Top`（要 CString 出参，直接 `GetName` 无参会报 `Wrong number of arguments ... argument 2`） |
| `$sch GetPageCount $st` | `1` |
| `$sch NewInstsIter $st` → `NextInst $st` | 返回 `DboSchematicInstsIter`；前 5 个实例类型都是 **12**（`DRAWN_INSTANCE`） |
| `$sch NewGlobalsIter $st` → `NextGlobal $st` | 12 个 |
| `$sch NewOffPageConnectorsIter $st` → `NextOffPageConnector $st` | 要带 `$st`（只传 sch → `No matching function`）；该原理图 0 个（顶层没有 offpage） |
| `$sch NewPortsIter $st` → `NextPort $st` | 要带 `$st`；0 个 |
| `$sch NewChangedPagesIter $st` → `NextPage $st` | 1 个（刚打开时也会列出 1 个，语义未深究） |

对应迭代器释放命令：`delete_DboSchematicInstsIter` / `delete_DboSchematicGlobalsIter` / `delete_DboSchematicOffPageConnectorsIter` / `delete_DboSchematicPortsIter` / `delete_DboSchematicChangedPagesIter`。

## 8. 按 id / 名称反查对象（2026-12-17）

| 调用 | 实测（PS15） |
| --- | --- |
| `$page GetWire <id:int> $st` | 返回 `DboWire`（649924 → `GetNetName`=N649924）；纯字符串参数 → `No matching function` |
| `$page GetPartInst <id:int> $st` | 返回 `DboPartInst`（650852，与遍历首件同一个）；`<CString name> $st` 被接受但对 `"R754"` 返回 NULL；纯字符串 → `No matching` |
| `$sch GetNet <CString name> $st` | 返回 `DboSchematicNet`（`"N649924"`）；纯字符串或 int → `No matching` |

## 9. `DboDesign` 杂项 getter

| 调用 | 实测 |
| --- | --- |
| `$d IsFlatDesign $st` | PS15（平面设计）= **1**；HSD_FPGA（层级）= **0**（真实含义：是否为平面设计，不只是"点火"） |
| `$d GetRootName $out` | `PS15`（CString 出参） |
| `$d HasBoardNetlistGenerated` | `1` |
| `$d LimitExceededNets` | `0` |
| `$d GetModifiedFlatNets` | 返回 `std::map<unsigned long,int>*`（裸指针，Tcl 侧无访问器） |

## 10. 其余页面 getter / 连接查询（2026-12-17）

| 调用 | 实测（PS15） |
| --- | --- |
| `$page GetLastTransactionNumber`（零参） | `0` |
| `$page GetLabelState 0` / `1` | 都返回 `-1` |
| `$page GetOffPageConnectorFromID 0` | `NULL` |
| `$page GetConnectionCount $CPoint $st` | wire 端点处 = **2**（点 + 状态，返回 int） |
| `$page GetConnection $CPoint` | 返回 `DboConnection*`（点处无状态参） |
| `$page GetWireAtJunction $CPoint $st` | wire 普通点返回 `NULL`（那里没有 junction）；不崩 |
| `$page GetPartInstFromSch <CString> $st` | 纯字符串 → `TypeError ... argument 2 of type 'CString const'`；`CString` 可调但 `"R754"` 返回 NULL（参数不是位号） |
| `$d GetNetOccurrence` | overloaded：无参 / `$st` / `CString` 全 `No matching function` → Tcl 不可调 |

`DboConnection` 的后续用法未展开（拿到指针后可继续 `GetObjectType` 等）。

## 11. DboConnection / 内部名反查 / NetOccurrenceByRef（2026-12-17）

- **`DboConnection` 是裸指针**：`$page GetConnection $cp` 拿到的 `_xxx_p_DboConnection` 直接当命令调用会报 `invalid command name "_..._p_DboConnection"`（`$conn GetObjectType` 同样）→ Tcl 侧拿不到它的方法，仅可用于判存在。
- **`$page GetPartInst [mk "INS649982"] $st`**：名称重载用的是 **内部 partinst 名（`INS…`）**，不是位号：`INS649982` 返回 DboPartInst；`INS650852`、`R754` 返回 NULL。`GetPartInstFromSch` 对同一名字行为一致。
- **`$d GetNetOccurrenceByRef [mk "N649924"] "/" 0 $st`**：第 2 参必须 `CString`（纯字符串报 `TypeError ... argument 2 of type 'CString const &'`）；分隔符 "/"、bPhysical 0/1 都可；返回 `DboNetOccurrence`，其 `GetNetName $out` 返回 `N649924`。传 canonical 路径 `@x.ps15(sch_1):n649924` 返回 NULL（不是 path 语法）；HSD_FPGA 上用平网名 `DDR3.RAS` 也能拿到对象（GetPathName=`DDR3.RAS`）。

## 12. `DboNetOccurrence` 对象方法（2026-12-17）

从 `GetNetOccurrenceByRef` 拿到的对象（PS15 `N649924` / HSD `DDR3.RAS`）实测：

| 调用 | 结果 |
| --- | --- |
| `$no GetPathName` / `$no GetRefPathName` | 返回**纯 Tcl 字符串**（`N649924` / `DDR3.RAS`）；同名重载 `GetRefPathName $outCString` 也接受（返回 DboState、出参同值） |
| `$no GetIdPathName` | `0/135`（PS15）/ `0/142066`（HSD） |
| `$no GetDepth $st` | `1` |
| `$no GetSchematicNetId $st` | `9935652`（int） |
| `$no GetFlatNet $st` | `DboFlatNet*` |
| `$no GetNet $st` | `DboSchematicNet*` |
| `$no GetCanonicalName 0` | `@X.PS15(sch_1):N649924`（混合大小写） |
| `$no GetCanonicalName 1` | `@x.ps15(sch_1):n649924`（全小写，**与 `DboDBQuery_sGetAllFlatNetsOfDesign` 的 canonical key 完全一致**） |

- `GetDepth` / `GetSchematicNetId` / `GetFlatNet` / `GetNet` 都**要带 `$st`**（不带报 `Wrong number of arguments ... argument 2`）；
- `GetCanonicalName` 是带 bool 的 overload（0/1 改变大小写），不带参数会 `No matching`；
- 方法全集（从 invalid method 报错里抄到）：`GetObjectType`(67) / `GetSchematic` / `GetPathName` / `GetRefPathName` / `GetNetName` / `GetNet` / `GetDeletedNet` / `GetFlatNet` / `GetCanonicalName` / `GetSchematicNetId` / `GetInstance` / `NewEffectivePropsIter` / `GetEffectivePropStringValue` / `GetIdPathName` / `GetDepth` / `GetBackannotation` 等。

**`DboNetOccurrence` 其余方法（2026-12-17 追加）**

| 调用 | 结果 |
| --- | --- |
| `$no GetSchematic $st` | `DboSchematic*` |
| `$no GetInstance $st` | `DboBaseObject*`，`GetObjectType`=**72**（`SCHEMATIC_NET_SCALAR`） |
| `$no GetDeletedNet $st` | `NULL` |
| `$no NewEffectivePropsIter $st` | 4 个属性：`Line Width=Default`、`Color=Default`、`Name=N649924`、`Line Style=Default` |
| `$no GetEffectivePropStringValue [mk "Net Name"] $out` | `N649924`（返回 DboState） |

## 13. `DboInstOccurrence` 额外访问器（2026-12-17）

`oc = DboOccurrenceToDboInstOccurrence` 从 root 子 occurrence 取得（PS15 第一页首个，R701）：

| 调用 | 结果 |
| --- | --- |
| `$oc GetPathName $out` | `R701`（**必须带 CString 出参**；无参调用 → `No matching function`） |
| `$oc GetRefPathName $out` | `R751`（注：与 `GetPathName` 在这条 occurrence 上不同） |
| `$oc GetDepth $st` | `1` |
| `$oc GetInstance $st` | `DboBaseObject*`，`GetObjectType`=**13**（`PLACED_INSTANCE`） |
| `$oc GetReference` / `GetReferenceDesignator` / `GetPathName $out` | 都是 `R701`（前两个来自 §5） |

**`DboInstOccurrence` 其余（2026-12-17 再追加，PS15 首个 child，object type 66 `INST_OCCURRENCE`）**

| 调用 | 结果 |
| --- | --- |
| `$oc GetId $st` | `29` |
| `$oc GetIdPathName $out` | `0/29`（**带 CString 出参**；无参 → `No matching`） |
| `$oc GetHierPathName $out` | 空串（PS15 平面） |
| `$oc GetImplementationName $out` | `PS15` |
| `$oc GetDesignator $out` | 空串 |
| `$oc GetPartValue $out` | `10` |
| `$oc GetPathNameNumber $out` | `R701.`（**出参是 CString**；带 `$st` → `No matching`） |
| `$oc GetInstChildrenCount $st` | `0` |
| `$oc HasChildren $st` | `1`（**必须带 `$st`**；无参 → `Wrong number of arguments ... self`） |
| `$oc IsPrimitive $st` / `IsRecursive $st` | `1` / `0` |
| `$oc GetContents $st` | `NULL` |
| `$oc GetPartInst $st` | `DboPartInst*` |
| `$oc GetEffectivePropStringValue [mk "Value"] $out` | `10`（返回 DboState） |
| root occurrence 的 `GetObjectType` | `66`（`INST_OCCURRENCE`）；`GetParent`→DboBaseObject、`GetOwner`→`DboDesign`（类型 4） |

**导航方法 + PartInst 字段对照（2026-12-17 再追加）**

- `$oc GetSchematic $st` → `DboSchematic*`
- `$oc GetInstOccurrenceByRef [mk "R701"] 0 $st` / `1 $st`、`GetInstOccurrenceByHierPath [mk "R701"] $st`、`GetInstOccurrenceByName [mk "R701"] $st` → 用位号当名字全部返回 **NULL**（参数应是别的名字/路径，未定）
- `$oc GetNetOccurrence` / `GetTitleBlockOccurrence` / `GetOffPageOccurrence` 零参 → 全 `No matching function`（overloaded，需要额外参数）
- **位号差异（PS15 实测）**：首个 child occurrence 的 `GetReference` / `GetPathName` = `R701`，但 `GetRefPathName` = `R751`；其 `$oc GetPartInst $st` 得到 id=649992 的 `DboPartInst`，`GetReference`/`GetReferenceDesignator` = `R751`、`GetPartValue` = `10`。而 `$page NewPartInstsIter` 的第一个 partinst 是另一个（id=650852，R754，Value=470k）。
  → **不要假设 occurrence 的 Reference 与 PartInst 的 Reference 相同**，要按需选源。

## 14. `DboPartInst` 引脚 / 内容 / 标志 getter（2026-12-17，PS15 页面迭代器首件）

| 调用 | 结果 |
| --- | --- |
| `$pi GetPinCount $st` | `2` |
| `$pi GetPin 0 $st` | `DboPortInst*`（类型 16 `PORT_INSTANCE_SCALAR`）；`GetPinName`=`A`、`GetPinNumber`=`1` |
| `$pi NewPinsIter $st` → `NextPin $st` | `DboPartInstPinsIter`；共 2 个引脚 |
| `$pi GetPinByPinName [mk "A"] $st` | `DboPortInst*`（**要 CString**；纯字符串 → `TypeError ... argument 2 of type 'CString &'`） |
| `$pi GetPinByPinNumber [mk "1"] $st` / `FindPinByPinName [mk "A"] $st` | 都返回 `DboPortInst*`（同样要 CString） |
| `$pi CountPinsWithName [mk "A"]` | `1`（int；纯字符串同报 CString TypeError） |
| `$pi GetDefiningPart $st` | `DboLibPart*` |
| `$pi GetContents $st` | `NULL` |
| `$pi GetContentsViewType $st` | `5` |
| `$pi GetContentsLibName $out` / `GetContentsViewName $out` | 空串（返回 DboState） |
| 标志位（都带 `$st`） | `IsPrimitive`=1、`GetIsPrimitive`=1、`IsNetlistIgnore`=0、`IsPSpiceOnly`=0、`GetPinNamesAreVisible`=0、`GetPinNumbersAreVisible`=0、`GetPowerPinsAreVisible`=0、`GetPinNamesAreRotated`=1 |

## 15. 图形实例几何 getter（PartInst 继承自 DboGraphicInstance，2026-12-17）

| 调用 | 结果 |
| --- | --- |
| `$pi GetLocation $st` | `CPoint*`：`sGetCPointX/Y` 得 **980 / 340** |
| `$pi GetRotation $st` | `0` |
| `$pi GetMirror $st` | `0` |
| `$pi GetName $outCString` | `INS650842`（返回 DboState；**传 `$st` 会 `TypeError ... argument 2`**） |
| `$pi GetBoundingBox`（**无参**） | `CRect*`（传 `$st` → `Wrong # args ... argument 2`）；`DboTclHelper_sGetCRectTopLeft/BottomRight` 返回 `CPoint*`（TL x=975 等） |
| `$pi GetBBox $st` | 不存在（`Invalid method`） |

## 16. `DboLibPart`（GetDefiningPart 返回）与 `DboState.GetExtendedText`（2026-12-17）

`$pi GetDefiningPart $st` → `DboLibPart*`（object type **24** = `LIBRARY_PART`）：

| 调用 | 结果（PS15 R754 之类 0603 电阻的 library part） |
| --- | --- |
| `$lp GetName $outCString` | `RES_H.Normal`（返回 DboState；传 `$st` → `TypeError ... argument 2`） |
| `$lp GetReference $out` | `R` |
| `$lp GetReferenceDesignator $out` | `R?` |
| `$lp GetPartValue $out` | 空串 |

`DboState.GetExtendedText`（零参）：返回 `CString*`（要 `sGetConstCharPtr` 读），实测（即使 `SaveDesign` 成功 OK=1）文本也是**空串**——错误详情还是看 `$s Message $out` + `Code`/`Severity`。

## 17. `DboDesign` 级 occurrence 反查（2026-12-24，PS15）

| 调用 | 结果 |
| --- | --- |
| `$d GetInstOccurrenceByRef [mk "R754"] "/" 0 $st` | 返回 `DboInstOccurrence*`：`GetReference`/`GetPathName`=`R704`、`GetRefPathName`=`R754` |
| `$d GetInstOccurrenceByRef [mk "R751"] "/" 0 $st` | 返回 `DboInstOccurrence*`：`GetReference`=`R701`、`GetRefPathName`=`R751` |
| `$d GetInstOccurrenceByRef [mk "R701"] "/" 0 $st` | `NULL` |
| `$d GetInstOccurrenceByName [mk name] "/" $st`（R754/R701/R751） | 全 `NULL` |
| `$d GetOccurrence 29 $st` / `0 $st` | `NULL` |
| `$d GetOffPageOccurrence 0 $st` | `NULL` |
| `$d GetTitleBlockOccurrence 0 $st` | `NULL` |

**关键**：`GetInstOccurrenceByRef` 的 pathname 匹配的是 **`GetRefPathName`**（不是 `GetReference`/`GetPathName`）——传 `"R754"` 得到的是 `GetReference=R704` 的那个 occurrence；传 `"R751"` 得到 `GetReference=R701`。这也解释了 §13 里 R701/R751 位号不一致现象：**同一 occurrence 的 `GetRefPathName` 与 `GetPartInst` 的 Reference 一致（R751），而 `GetReference`/`GetPathName` 是另一个位号（R701）**。
（`DboDesign_GetNetOccurrenceByRef` 用平网名，见 §11；`GetInstOccurrenceByRef` 用 RefPathName。）












