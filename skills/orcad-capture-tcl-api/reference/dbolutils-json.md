# `DboTclUtils` / 容器 helper：JSON 输出与 `std::string&` 出参的用法（实测）

`DboTclUtils_*` 里有一批"直接产出 JSON"的助手（属性块树、BOM、组件列表）。它们的签名在 `signatures-17.4.csv` 里**参数名和顺序都不可靠**，但用类型错误探测可以逐位确定。以下是全部实测结果。

## 1. 通用出参模式：`std::string&`

`signatures` 里写 `prStrJSONProp`，实际类型是 **`std::string &`**，必须用 `sMakeStdStr` 造对象：

```tcl
proc mk {v} { return [DboTclHelper_sMakeCString $v 0] }
set out [DboTclHelper_sMakeStdStr [DboTclHelper_sMakeCString ""]]   ;# 1 个参数：初始 CString
DboTclUtils_sGetDesignPartPropertyJSON $design $cstringSet $out
set json [DboTclHelper_sGetConstCharPtr $out]
DboTclHelper_sDeleteStdStr $out
```

坑：`sMakeStdStr` **不接受零参**（零参报 `No matching function for overloaded`），必须给一个 `CString`。空 `std::string` 被 `sGetConstCharPtr` 读出来会得到指针字符串（形如 `_xxxx_p_CString`），非空才返回正文——所以判空要用 `string length` 而不是比较内容。

## 2. `DboTclUtils` 逐个实测

### 2.1 `sGetDesignPartPropertyJSON`：属性块 JSON

```tcl
DboTclUtils_sGetDesignPartPropertyJSON <design> <CStringSet> <std::string&>
```

- 第 2 参是 **`std::set<CString>&`**（要 `sMakeCStringSet` 造，传字符串会报 `argument 2 of type 'std::set< CString > &'`）；
- 第 3 参是 `std::string&`（见 §1）。
- 实测输出（PS15 与 HSD_FPGA 均为）：`{"Pkgs":[]}` —— 结构是"按封装的属性块列表"，这两个样本设计里没有 CIS 属性块，所以为空。**schema 形状确认，内容为空**。

### 2.2 `GetPropertyBlockHierachy`：属性树（**11.8 KB 真实 JSON**）

```tcl
set p [DboTclUtils_GetPropertyBlockHierachy <design> <CString propName>]   ;# 返回 CString*
set json [DboTclHelper_sGetConstCharPtr $p]
```

`GetPropertyBlockHierachy $design "Value"` 在 HSD_FPGA 上返回 11,829 字节，结构（截断样例）：

```json
{"Name":"BlockTree",
 "IsFlatDesign":false,
 "attrShowCheckBox":true,
 "attrRMBMenuItemsShow":true,
 "onRMBMenuClick":{"attrItems":{
   "rmbselectallchildren_pb":{"attrItemLabel":"Select All Children","attrEnabled":true},
   "rmbunselectallchildren_pb":{"attrItemLabel":"Unselect All Children","attrEnabled":true}}},
 "data":[
   {"name":"X.DSN","nodeType":"rootocc","ref":"0","value":"Value","id":"1",
    "refRange":{"IsDataMigrated":1},
    "refCount":[
      {"name":"Value=0","count":{"*":6,"R":6}},
      {"name":"Value=0.28","count":{"*":1,"R":1}},
      {"name":"Value=01_SWITCH_REG","count":{"*":1,"Power Supply":1}},
      {"name":"Value=1.2k","count":{"*":2,"R":2}},
      {"name":"Value=1.8u","count":{"*":3,"L":3}}
    ]}
 ]}
```

要点：

- `data[].nodeType` 见 `rootocc`；层级设计 `IsFlatDesign=false`，平面设计为 `true`；
- `refCount[]` 是**该属性值的分布统计**：`count` 里 `*` 是总数，其他键是**符号类型/参考类型**（`R`、`L`、`Power Supply`、`FPGA`…）；
- 这是"属性编辑器/批量改属性"面板的数据源——要做"按某属性值筛选器件"，直接拿这棵树，不用自己遍历。

### 2.3 `GetReferencePrefix`：位号前缀

```tcl
set p [DboTclUtils_GetReferencePrefix [DboTclHelper_sMakeCString "R101"]]   ;# 返回 CString*
set prefix [DboTclHelper_sGetConstCharPtr $p]                               ;# "R"
```

纯函数，不需要 design。

### 2.4 `GetReferenceFromID`：**只要 2 个参数**

```tcl
set p [DboTclUtils_GetReferenceFromID <design> <CString id>]   ;# 第三参会报 Wrong # args
set ref [DboTclHelper_sGetConstCharPtr $p]
```

ID 是**字符串**（`GetId` 的返回值直接用，如 `"0"`、`"650852"`）。

### 2.5 `sGetPartRefAllOccOfParts`：参数顺序与 CSV 不同

CSV 写的是 `pDesign,pOccId,pPropToRead,prStrJSONProp`，实测 **第 2 参要 `std::set<CString> const&`**：

```tcl
DboTclUtils_sGetPartRefAllOccOfParts <design> <CStringSet> <CString propToRead> <std::string&>
```

（传字符串当第 2 参会报 `argument 2 of type 'std::set< CString > const &'`。）

## 3. 容器 helper 全表

| 容器 | 创建 | 增 | 查 / 读 | 删 |
| --- | --- | --- | --- | --- |
| `std::set<CString>` | `sMakeCStringSet`（零参） | `sInsertToCStringSet pSet pStr` | `sFindInCStringSet pSet pStr` | `sDeleteCStringSet` |
| `std::string` | `sMakeStdStr <CString>` | `sSetCString pStr pVal` | `sGetConstCharPtr` | `sDeleteStdStr` |
| `std::vector<std::string>` | `sMakeStdVector` | `sPushBackToVector pVec char const *` | `sGetVectorSize` / `sGetConstCharPtrFromVector pVec i` | `sRemoveFromVector pVec i` |
| `std::map<string,string>` | `sGetStringMap`（取得现有 map） | `sAddToStringMap pMap key value` | `sGetStringMapData pMap pVectorStr` / `sGetValueFromStringMap` | `sDeleteStringMap` |

**注意**：`sFindInCStringSet` 对刚插入的值返回 **0**，看起来不是"找到/未找到"的布尔语义（可能是索引或别的含义），未验证清楚，别拿它做成员判断——要做成员判断就自己维护 Tcl 列表。

## 4. 结论与坑

1. `signatures-17.4.csv` 对 `DboTclUtils_*` 的**参数名与顺序不可信**，逐位探测（传错类型看报错）是唯一可靠办法；
2. `std::string&` 出参必须 `sMakeStdStr <CString>`，零参调用会失败；
3. 出参 JSON 直接是字符串，**可以用 `orjson_parse` 接手**继续加工（宿主里 `orjson_*` 可用）；
4. `GetPropertyBlockHierachy` 是现成的"属性值分布树"，做批量改属性/按值分组工具时优先用它，别自己算。

## 5. 另外四条 `DboTclUtils_*`（2026-12 实测，含参数类型与重载情况）

测试环境：17.4 x64 + `orDb_Dll_Tcl64.dll`，设计 PS15（21 页 31 器件）与 HSD_FPGA，headless。逐条记录"官方 CSV 怎么写 → 实测真实类型"。

### 5.1 `sGetSelectedPartPropertyJSON` —— 参数表解出，但 headless 输出为空

CSV：`pDesign,pOccID,pPropToIgnoreSet,prStrJSONProp`

| 位置 | CSV 名 | 实测类型 | 证据 |
| --- | --- | --- | --- |
| 1 | pDesign | `DboDesign` | — |
| 2 | pOccID | **`DboDWord`** | 传 CString 报 `TypeError ... argument 2 of type 'DboDWord'`；**直接传 Tcl 整数**（如 `650852`）即可，不需要 helper |
| 3 | pPropToIgnoreSet | `std::set<CString>&` | 同族函数 `sGetDesignPartPropertyJSON` 的同类报错 |
| 4 | prStrJSONProp | **`std::string&`** | 传 CString 报 `argument 4 of type 'std::string &'` |

```tcl
set out [DboTclHelper_sMakeStdStr [DboTclHelper_sMakeCString ""]]
DboTclUtils_sGetSelectedPartPropertyJSON $design $occId $ignoreSet $out
```

headless 行为：对 **12 个 occurrence id**（根 `0`、`29`、`124`、`8`、`44`…）逐个调用，**全部返回 `1`、输出 std::string 保持为空**；ignoreSet 空/含 `Value` 元素也相同。结论：参数表确认，返回值 1 表示"调用成功"，但 headless 没有 GUI 选中上下文 → 无数据。**要在 Capture 里带选中器件调才可能有内容。**

### 5.2 `GetComponentsAndCountInJSON` —— 17.4 的 Tcl 绑定不可调用

CSV：`params=[]`、`note=overloaded-C++`。实测：

- 零参：`No matching function for overloaded 'DboTclUtils_GetComponentsAndCountInJSON'`
- 穷举 340 组 `design` 打头 + 1..4 个 `{CStringSet, CString, std::string, int}` 组合：**0 命中**
- 再穷举 84 组不带 design 的 `{CStringSet, CString, std::string, int}`（1..3 参）：**0 命中**
- 首参换成 `DboSession` / `DboLib` / `DboPage` / `DboSchematic` / CString / int / CStringSet + 第二参 std::string/CString：全是 `No matching function`

结论：**C++ 重载在 Tcl 侧没有可用签名**，17.4 下无法调用（不是参数没猜对，是所有候选类型都被拒）。写工具时不要依赖它，用 `DboTclUtils_GetPropertyBlockHierachy` 或 `DboSchematic_NewInstsIter` 自己数。

### 5.3 `sGetTIPartsData` —— 6 个纯字符串参数，返回 `std::string*`

CSV：`pDesign,pTIVersion,pModelLibVersion,pOSVersion,pForumURL,pPartsURL`

```tcl
set p [DboTclUtils_sGetTIPartsData $design "17.4" "" "" "" ""]   ;# 返回 std::string*
set json [DboTclHelper_sGetConstCharPtr $p]
```

实测输出（95 字节）：

```json
{"TI_Installed_Version":"17.4","Model_Lib_Version":"","OS_Version":"","ForumURL":"","Parts":[]}
```

- **返回值直接是 `std::string*`**，没有出参；多传一个第 7 参（std::string）会报 `Wrong # args ... argument 7`；
- **6 个参数要传纯 Tcl 字符串**：若传 `sMakeCString` 造的 `CString*`，输出里会变成指针名（`"_e0c6..._p_CString"`，199 字节）——这是少见的"coerce 不生效"的坑；
- `Parts` 数组在 PS15 上是空的（该设计没有 TI 料号数据）。

### 5.4 `sFindSimilarPartBasedOnProp` —— arg4 是集合不是串，测试输入返回 -2

CSV：`pDesign,pstrPartInfoJSON,pstrPropNameJSON,pPropToRead,prStrJSONProp`

| 位置 | 实测类型 | 证据 |
| --- | --- | --- |
| 1 | DboDesign | — |
| 2 | `CString`（partInfo JSON） | 传 CString 可进到下一参 |
| 3 | `CString`（propName JSON） | — |
| 4 | **`std::set<CString> const&`**（不是 CSV 写的 pPropToRead） | 传 CString 报 `argument 4 of type 'std::set< CString > const &'` |
| 5 | `std::string&` | 传 CString 报 `argument 5 of type 'std::string &'` |

```tcl
DboTclUtils_sFindSimilarPartBasedOnProp $design $partInfoJson $propNameJson $propSet $out
```

实测：`partInfo` 取 `{}` / `{"PartName":"R"}` / `{"name":"R","value":"0"}` / `[]`，`propName` 取 `[]` / `["Value"]` / `{"Value":1}`，**12 种组合全部返回 `-2`、输出为空**。返回 `-2` 大概率是"找不到/输入不合 schema"；**真正的 `partInfoJSON` 结构未知**（官方 tcl 无调用点，只能从面板 JS 或真机试）。

## 6. 第二批：再解五条（2026-12-16 实测）

环境同上（17.4 x64，PS15 / HSD_FPGA）。

### 6.1 真实类型是 `std::vector<std::string>` 与 `std::set<CString>` 的参数位

先用错误类型逼出来，再跑通：

| 命令 | 实测签名 | 返回 |
| --- | --- | --- |
| `sGetDesignPartGroupByOccJSON` | `(DboDesign, CStringSet, **std::vector<std::string>**, std::string&)` | 返回 1，JSON `{"PartsList":{"Parts":[]}}` |
| `sGetActiveDesignComponents` | `(DboDesign, CStringSet, **std::vector<std::string>**, CStringSet, std::string&)` | 返回 1，JSON `{"Design":"<path>","AllProps":[],"PartsList":{"Parts":[]}}`（109 B） |
| `sGetDesignPartGroupByMatchProp` | `(DboDesign, CStringSet, CStringSet, **std::vector<std::string>**, std::string&)` | 返回 1，JSON `{"PartsList":{"Parts":[]}}` |
| `sGetPartRefAllOccOfParts` | `(DboDesign, CStringSet, CStringSet, std::string&)` | 调用**直接崩溃**（见下） |

证据：传 `CString` 当第 3 参报 `argument 3 of type 'std::vector< std::string > const &'`；传 `CString` 当第 2 参报 `argument 2 of type 'std::set< CString > const &'`。

**`std::vector<std::string>` 的构造与用法**（实测）：

```tcl
set vec [DboTclHelper_sMakeStdVector]
DboTclHelper_sGetVectorSize $vec                       ;# 初始 0
DboTclHelper_sPushBackToVector $vec "Value"            ;# 传纯 Tcl 字符串 -> 正确入列
DboTclHelper_sGetConstCharPtrFromVector $vec 0         ;# -> "Value"
```

**坑**：`sPushBackToVector $vec [DboTclHelper_sMakeCString "x"]` 会把**指针名**（`_xxxx_p_CString`）当成字符串塞进 vector —— 与 `sGetTIPartsData` 同一类问题：凡是 `std::string`/`char const*` 参数位，都要传纯 Tcl 字符串。

在 PS15 / HSD_FPGA 上，这三条即使把 `Reference`/`Value` 放进 set、vector 也非空，**`Parts` 数组仍是空**（`AllProps` 也是空）——大概率需要 GUI 会话里的组件/选择上下文，或该设计没有 CIS 组件数据。**签名已确认，内容为空**。

### 6.2 `sGetPartRefAllOccOfParts` 会崩进程

```tcl
DboTclUtils_sGetPartRefAllOccOfParts $design $set1 $set2 $out
# tclsh 以 -1073741819 (0xC0000005 access violation) 退出
```

之前传 `(design, set, CString, std)` 报 `argument 3 of type 'std::set< CString > const &'`（说明第 3 参是 set）；换成两个 set 后进程直接崩。**不要调用**，除非在可丢弃的子进程中试。

### 6.3 `GetDesignHierarchyInJSON` / `...WithoutPages`：只吃 1 个参数

```tcl
set p  [DboTclUtils_GetDesignHierarchyInJSON $design]              ;# 返回 CString*，PS15 上 682 B
set p2 [DboTclUtils_GetDesignHierarchyInJSONWithoutPages $design]  ;# 587 B
```

- 传 `$design` 之外的任何组合（`design + std::string` / `design + CString` / `design + set + std`）都报 `No matching function for overloaded`——**重载只有一个可用签名：单参数 design**；
- JSON 结构（`DesignTree`）样例：

```json
{"Name":"DesignTree","IsFlatDesign":true,
 "onRMBMenuClick":{"attrItems":{"rmbselectallchildren_wp":{...}}},
 "data":[{"name":"X.DSN","nodeType":"rootocc","ref":"0","id":"1",
          "refRange":{"IsDataMigrated":1,"page":[{"PAGE1":{"global":{"*":[{"start":"700","end":"799"}]}}}]},
          "refCount":[{"name":"PAGE1","count":{"*":...}}]}]}
```

`WithoutPages` 版本把 `page`/`refRange` 内容去掉，其余同构。

### 6.4 `GetDesignFlatNetNameInJSON`：9.5 KB 的真实网络 JSON

```tcl
set p [DboTclUtils_GetDesignFlatNetNameInJSON $design]     ;# 只要 DboDesign*，返回字符串
```

PS15 上输出 9,539 字节，结构：

```json
{"Design":{"Occ":{"root":{"Pages":{"PAGE1":{"Wire":[
   {"ID":"649924","SchNetName":"N649924","FlatNetName":"N649924"},
   {"ID":"649928","SchNetName":"N649924","FlatNetName":"N649924"}
 ]}}}}}}
```

**用途**：把"页内网络名 → 展平网络名"的映射一次拿全，做跨页网络追踪/重名网络合并时直接用，不用自己沿 `DboWire_GetNet` 走。传 CString 路径会报 `argument 1 of type 'DboDesign *'`。

### 6.5 其它两条

| 命令 | 实测 |
| --- | --- |
| `GetOptionStringCmdVal` | `(CString name, CString default) -> CString*`；**必须传 `CString` 对象**（传纯字符串报 `argument 1 of type 'CString const &'`）。headless 读 `capPDFDriver` 得到默认值 `"none"`（会话里没该偏好） |
| `sGetETOEURL` | 第 1 参必须是 **`DboPlacedInst *`**（`DboPartInst` 不行，报 `argument 1 of type 'DboPlacedInst *'`）；`(placedInst, CString pkg, CString partID)` |

## 7. 参数传法的总规律（踩了三次后总结）

| 参数类型 | 正确传法 | 传错的表现 |
| --- | --- | --- |
| `CString const &` / `CString *` | `sMakeCString` 造的 `CString*` | 报 `TypeError ... of type 'CString const &'`；**或**在 JSON 输出里变成 `_xxxx_p_CString` |
| `char const*` / `std::string` | **纯 Tcl 字符串** | 传 `CString*` 会把指针名写进输出（`sGetTIPartsData`、`sPushBackToVector`） |
| `std::string &`（出参） | `sMakeStdStr [sMakeCString ""]` | 传 `CString*` 报 `argument N of type 'std::string &'` |
| `std::set<CString> const &` | `sMakeCStringSet` + `sInsertToCStringSet` | TypeError |
| `std::vector<std::string> const &` | `sMakeStdVector` + `sPushBackToVector`（纯字符串） | TypeError |
| `DboDWord` | 直接传 Tcl 整数 | TypeError |
| `std::string`（`GetBOMJSON` 的 `pInputJSON`） | **纯 Tcl 字符串**，且**只能用 `{}`**——结构不对会崩进程 | 崩溃 |

**BOM 入参的警告**（实测）：`DboTclBom_GetBOMJSON $design "{}"` 正常返回 405 B；但传 `{"outputFormat":["Part Reference","Quantity"],"keyProp":[]}` 时 **tclsh 直接 access violation 退出**（-1073741819）。要用非空入参，先照 `DboTclBom_GetBOMOptionsJSON` 返回的 `OutPutFormatProps` 结构拼，并且**放在可丢弃子进程里试**。

## 8. 第三批 DboTclUtils：解释器 / 版本 / 剩下三条（2026-12-16）

| 命令 | 实测结果 |
| --- | --- |
| `DboTclUtils_GetTclInterpreter` | 零参，返回 `_xxxx_p_Tcl_Interp` |
| `DboTclUtils_sSetInterpAndGetPkgVersion $interp` | **返回纯 Tcl 字符串**：`17.4.2019033 (4064022)`（Capture 版本 + build）。**不要**再套 `sGetConstCharPtr`（会报 `No matching function`） |
| `DboTclUtils_EvalTCLCommand $cmd $out` | arg2 类型是 **`char *&`**；传 Tcl 字符串 / `0` / `CString*` 全是 `TypeError ... argument 2 of type 'char *&'` → **Tcl 侧不可调** |
| `DboTclUtils_CreateJSONForProperties $props $defProps $objType $appName` | 必须 4 参；arg1 要 `std::map< std::string,int > const &`，而 Tcl 只有 `sGetStringMap`（`map<string,string>`，`sAddToStringMap` 返回 1），传进去报 TypeError → **Tcl 侧不可调** |
| `DboTclUtils_ConvertDBObjectToSWIGId $interp $obj $CString` | 返回 1，把对象指针串写进 CString（design → `_xxxx_p_DboDesign` 这种）——**不是数字 SWIG id** |

`sSetInterpAndGetPkgVersion` 这条可以直接用来在插件里报 Capture 版本：拿 `GetTclInterpreter` 的返回值当参数即可，无需额外 helper。
