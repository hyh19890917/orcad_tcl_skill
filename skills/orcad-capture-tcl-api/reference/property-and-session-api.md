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

## 3. 实测记录（2026-12-16）

- 测试设计：`PS15` 副本（1 页 31 器件）
- 属性枚举：PartInst 51 / Net 2 / Design 31 / Page 31，全部正常返回，无崩溃
- Session：`GetActiveDesign` 打开前 NULL、后为 design 指针；`NewDesignsIter` 1 个；`GetDesignDataVersion` = 4
