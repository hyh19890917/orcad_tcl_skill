# 属性枚举与会话/设计 API（实测，17.4 x64 headless）

两块：**枚举任意对象的全部有效属性**（`NewEffectivePropsIter`）和 **DboSession 级的活动/已打开设计查询**。全部在 PS15 副本上实测。

## 1. 属性枚举：`NewEffectivePropsIter` + `NextEffectiveProp`

官方范式（`capCustomSamples/capCommServerMethods.tcl::GetEffectiveProps`，可直接抄）：

```tcl
set st [DboState]
set it [$obj NewEffectivePropsIter $st]
set nm [DboTclHelper_sMakeCString]
set vl [DboTclHelper_sMakeCString]
set ty [DboTclHelper_sMakeDboValueType]     ;# 不透明；读不出数值
set ed [DboTclHelper_sMakeInt 0]
set rc [$it NextEffectiveProp $nm $vl $ty $ed]   ;# 返回 DboState
while {[$rc OK] == 1} {
    set name  [DboTclHelper_sGetConstCharPtr $nm]
    set value [DboTclHelper_sGetConstCharPtr $vl]
    set editable [DboTclHelper_sGetInt $ed]
    # ... 处理 name/value/editable ...
    set rc [$it NextEffectiveProp $nm $vl $ty $ed]
}
delete_DboEffectivePropsIter $it
```

要点：

- `NextEffectiveProp` 需要 **4 个出参**：`CString name`、`CString value`、`DboValue::ValueType*`（`sMakeDboValueType`）、`int`（`sMakeInt`）；返回 `DboState`。
- 终止条件：`[$rc OK]` 为 0（`OK` 是 DboState 的方法，返回 1/0）。
- 迭代器用 `delete_DboEffectivePropsIter` 释放（对象类型是 `DboEffectivePropsIter`）。
- 不同对象的属性数量（PS15 实测）：

| 对象 | 属性数 | 实测样例（name = value, editable） |
| --- | --- | --- |
| `DboPartInst`（R754） | **51** | `PCB Footprint = res_0603`、`Part_Number = FC-RES-0141`、`Description = Thick Film Resistor 470k 1% 0.063W 0603 SMD`、`Manufacturer = Panasonic`、`ALT_SYMBOLS = (res_0603_gd)`、`Reference = R754`、`Part Reference = R754`、`Name = INS650842`（editable=0） |
| `DboNet`（wire 上的 net） | **2** | `Net Name = N649924`(0)、`ID = 656110`(0) |
| `DboDesign` | **31** | `Name`、`Root View = PS15`、`Power Pins Visible = False`、`Create Time`、`Modify Time`、`Default * Font = Arial`（14 种默认字体）、`Default Placed Instance Is Primitive = True` … |
| `DboPage` | **31** | `Name = PAGE1`、`Page Number = 2`、`Size = Custom`、`X-Coordinate Size = 16500`、`Y-Coordinate Size = 11700`、四边 border 粗细/样式/可见性、`Color = Default`、`Label Color = Default`、水平/垂直 label 计数与顺序… |

**用途**：

- 想把某个器件/网络/页面/设计的**所有属性一次列出**（做属性检查、批量导出、表单）——用这个迭代器，别硬编码属性名；
- 页面尺寸/边框属性都在 `DboPage` 的 effective props 里（`X-Coordinate Size` / `Y-Coordinate Size`），比找专用方法稳；
- `editable`（int 出参）可以直接筛"可写属性"，再配合 `SetEffectivePropStringValue`。

## 2. DboSession：活动设计与已打开设计

```tcl
$sess GetActiveDesign          ;# 未打开任何设计 -> NULL；$sess GetDesign 打开后 -> 该 design
$sess NewDesignsIter $st       ;# 返回 DboSessionDesignsIter
  -> NextDesign $st            ;# 逐个取已打开 design（PS15 场景 1 个）
  -> delete_DboSessionDesignsIter $it
$sess GetDesignDataVersion     ;# 实测返回 4（PS15；猜测是数据版本号）
```

- `GetActiveDesign` 在 headless 下就是"最近打开/唯一打开的设计"；调用 `$sess GetDesign <path> $st` 之后立刻有值。
- `NewDesignsIter` 的迭代器类在 `iterators.md` 里登记为 `DboSessionDesignsIter` / `NextDesign`；空会话中为 0 个。

(相关但已在上文/他处记录：`DboSession_GetDesign` / `GetOpenDesign` / `GetOpenLib` / `RemoveDesign` / `MarkAllLibForSave` / `SaveDesign` / `SaveLib`。)

## 3. Occurrence 级属性 / CISDesign / 选择集（2026-12-16 追加）

### 3.1 `DboInstOccurrence` 的属性枚举

和 PartInst 同一套调用，但迭代器类型不同（用 `delete_DboInstOccurrenceEffectivePropsIter` 释放）：

```tcl
set it [$instOcc NewEffectivePropsIter $st]
# ... NextEffectiveProp $nm $vl $ty $ed 同 §1 ...
delete_DboInstOccurrenceEffectivePropsIter $it
```

PS15 实测（同一器件 occurrence vs partinst）：

| 对象 | 属性数 | 样例 |
| --- | --- | --- |
| `DboInstOccurrence`（R701） | **45** | `REUSE_ID=8`、`Name=INS649982`、`ID=29`、`Reference=R701`、`Designator=`、`Part Reference=R701`、`Value=10`、`Primitive=DEFAULT`；其余 occurrence：C710=46、M700=40、R700=45、M701=40 |
| `DboPartInst`（同一器件） | **51** | 见 §1（多出 `PCB Footprint` / `Part_Number` / `Description` 等器件库属性） |

**结论**：occurrence 属性 = 器件实例级覆盖 + 少量工程属性；要拿完整器件属性用 **PartInst**，要拿"这一处 occurrence 的取值"（variant 覆盖/位号/Value 等）用 **InstOccurrence**。`DboInstOccurrence_GetReference $out` 也能直接取位号。

### 3.2 变体（variant）相关的两层 API

**对象级（每个 partinst / instoccurrence / titleblock）：**

```tcl
$obj IsVariantPropMapEmpty          ;# PS15: 1（无变体属性）
$obj GetVariantProp $nameC $valueC  ;# 返回 1 找到 / 0 没找到；PS15 上 0、value 空
# 还有 AddVariantProp / ClearVariantMap / GetNextNewVariantProp（未逐一测）
```

官方 BOM 用法（`capGenerateBOM.tcl`）：先 `IsVariantPropMapEmpty`，非空再 `GetVariantProp`（occurrence 优先，再 partinst），最后才 `GetEffectivePropStringValue`。

**CISDesign 级（需要 CIS 设计对象）：**

```tcl
set cis [$design GetCISDesign $st]   ;# 返回 CISDesign*（headless 可用）；$design GetOpenCISDesign 在 headless 返回 NULL
$cis GetVariantCount                 ;# 零参：PS15 = 0（多传 out 会 Wrong # args argument 2）
$cis GetActiveVariant $outCString    ;# 返回空串（PS15 无活动变体）
$cis GetActiveBomVariantName $outCString ;# 返回空串
$cis GetDesign                       ;# 反查回 DboDesign
```

headless 里 `CISDesign_*` 命令共 **122** 条，变体相关：`GetActiveVariant` / `SetActiveVariant` / `GetVariantNames` / `GetVariantCount` / `AddVariant` / `DeleteVariant` / `RenameVariant` / `GetActiveBomVariantName` / `SetActiveBomVariantName` / `ApplyActiveVariantPropsToCaptureParts` / `NGetActiveVariants` / `NSetActiveVariants` / `GetBOMVariantContainer` / `GetSelectedVariant` / `SetSelectedVariant`。PS15 没有变体（count=0），所以这些都是空值返回。

**写变体属性（实测，headless，内存中、未保存）**：

```tcl
DboPartInst_AddVariantProp $pi $nameC $valueC        ;# 无返回；之后 IsVariantPropMapEmpty 1 -> 0
$pi GetVariantProp $nameC $outCString                ;# 返回 1，出参=写入值
$pi GetNextNewVariantProp $nmC $vlC $bNewFoundInt    ;# 3 出参；返回 1。样例 Part_Number / XYZ-999 / bNewFound=1
$pi ClearVariantMap                                  ;# 清空后 IsVariantPropMapEmpty=1
DboInstOccurrence_AddVariantProp $occ $nameC $valueC ;# occurrence 同样 (Value=777 -> GetVariantProp 返回 1)
```

**重要**：`GetEffectivePropStringValue` **不反映**变体值（写入 `Value=9999` 后读 effective 仍是 `470k`）；变体必须用 `GetVariantProp` 读——这正是官方 BOM 脚本的顺序（`IsVariantPropMapEmpty`→`GetVariantProp`→才回退 `GetEffectivePropStringValue`）。

**CISDesign 级：新建 / 激活变体（实测）**

```tcl
set cis [$design GetCISDesign $st]
set arr [new_CSStringArray]
CSStringArray_Add $arr [DboTclHelper_sMakeCString "V1"]   ;# Add 要 CString（传纯字符串 -> No matching function overloaded）
$cis AddVariant $arr                                      ;# 无返回；之后 GetVariantCount 0 -> 1
$cis SetActiveVariant [DboTclHelper_sMakeCString "V1"]    ;# 要 CString const&（传数组 -> TypeError）
set out [DboTclHelper_sMakeCString ""]
$cis GetActiveVariant $out                                ;# -> "V1"
```

实测：`CISDesign_AddVariant` 第 2 参是 `CSStringArray const &`（先用 `new_CSStringArray` 建，再 `CSStringArray_Add $arr $cstr` 填名字）；`SetActiveVariant` 第 2 参是 `CString const &`；激活后 `GetActiveVariant $out` 返回变体名 `V1`。`GetActiveBomVariantName` 此时仍为空（与 `GetActiveVariant` 不是同一回事）。

其它细节：

- `CSStringArray_GetCount $arr` 返回的是 `INT_PTR*`（`sGetInt` 读不了：`TypeError ... argument 1 of type 'int &'`）；
- `CISDesign_GetVariantNames` 的 overloaded 试过 0 参 / `std::vector` / `CSStringArray` 都不匹配；
- 以上改动只在内存（未 `SaveDesign`）；要落盘还要 `MarkAllLibForSave`/`SaveDesign`（并先备份副本）。

**变体能保存到文件吗？实测：`SaveDesign` 不持久化变体（2026-12-17）**

在 PS15 副本（`var15` / `var15b`）上做完整流程：

```tcl
DboPartInst_AddVariantProp $pi [mk "Value"] [mk "9999"]
catch {$pi MarkModified}
set cis [$design GetCISDesign $st]
set arr [new_CSStringArray]; CSStringArray_Add $arr [mk "V1"]
$cis AddVariant $arr
$cis SetActiveVariant [mk "V1"]       ;# 内存里 GetActiveVariant 返回 V1
set s [$session SaveDesign $design]   ;# 返回 DboState；[$s OK] == 1（成功）
```

- 文件确实被写过：201,728 → **202,240 字节**；`[$s OK]` 返回 1；再存一次仍 `ok=1`
- **但重新打开后**：`CISDesign_GetVariantCount` 回到 **0**、`GetActiveVariant` 为空、`$pi GetVariantProp "Value"` 返回 0、`IsVariantPropMapEmpty` = 1 —— **变体与变体属性都没落进 .DSN**
- 结论（headless 17.4）：`AddVariant` / `AddVariantProp` 只在内存生效；`SaveDesign` 不会把 CIS 变体写盘。要持久化得另找路径（CIS 数据库上下文的保存，或 Capture GUI 内的变体操作），未验证。
- 另测：`$cis ApplyActiveVariantPropsToCaptureParts`（**零参**可调，返回 0）之后 `GetEffectivePropStringValue "Value"` 仍是 `470k`——变体属性不会因为 Apply 改写 effective 值。`MarkModified` 返回 DboState 指针（非空）。

### 3.3 Capture 宿主的选择集命令（只有 GUI 里有）

用 `capAutoLoad` 在 Capture.exe 里 `info commands` 得到的选择相关命令（headless tclsh 里没有）：

```
GetSelectedObjects   GetSelectedPMItems
SelectAll   SelectObject   SelectObjectById   SelectObjectByOccId   SelectBlock   SelectPMItem
UnSelectAll   UnSelectObject   ZoomSelection   capSetAreaSelect   capObjectAlignment_ToggleMouseSelect
CISDesign_GetSelectedVariant / SetSelectedVariant
CISPartInst_AddOccIdToSelection / IsOccIdInSelection
```

实测：`GetSelectedObjects` 需有 SchematicView —— 无图纸视图时调用报 `RuntimeError Command Requires SchematicView`；`GetSelectedObject` / `GetSelectedPage` / `GetSelectedNet` 等名字**不存在**（只 `GetSelectedObjects` 一个）。

（capAutoLoad 探针脚本已删除；该机制可用于在 Capture 启动后注入测试脚本，见 [`plugin-lifecycle.md`](plugin-lifecycle.md)。）

## 4. 实测记录（2026-12-16）

- 测试设计：`PS15` 副本（1 页 31 器件）
- 属性枚举：PartInst 51 / Net 2 / Design 31 / Page 31，全部正常返回，无崩溃
- Session：`GetActiveDesign` 打开前 NULL、后为 design 指针；`NewDesignsIter` 1 个；`GetDesignDataVersion` = 4
