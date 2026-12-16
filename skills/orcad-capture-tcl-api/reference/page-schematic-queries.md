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

