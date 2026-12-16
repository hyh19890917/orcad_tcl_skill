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
