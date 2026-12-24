# 事实库（给模型直接取用 · 全部有出处）

> 用法：先读本文件拿到硬结论与精确签名；需要细节/推导过程再展开对应文档。
> 标注约定：`[实测]` 本机跑过；`[原文]` Cadence 自带 tcl 调用点；`[推断]` 未单独验证；`[未知]` 明确没验证，禁止当作事实输出。

## 1. 环境事实

- `[实测]` 17.4：`Capture.exe` 内 `info commands` = **9,830**；`tclsh` + `orDb_Dll_Tcl64.dll` = **6,112**；差 ~3,718 条宿主命令。
- `[实测]` 17.4 tcl = 8.6.5 x64；17.2 = 8.6.0 x64（`D:\Cadence\SPB_17.2`，少一层目录）；16.6 = 8.4.15 x86。
- `[实测]` `tcl_platform(wordSize)` 在 Windows 上恒为 4，**不能用来判 ABI**。
- `[实测]` Dbo DLL 路径：17.4 `tools\bin\orDb_Dll_Tcl64.dll`；16.6 `tools\capture\orDb_Dll_Tcl.dll`。
- `[实测]` 命令数：16.6 = 4,962；17.2 = 6,022；17.4 = 6,109（`commands-*.txt` 口径）。
- `[实测]` `DboTclBom_*`（BOM JSON 助手）**17.x 才有**，16.6 `invalid command name`。
- `[实测]` PDF 脚本层位置：16.6 `tclscripts\capUtils\capPdfUtil.tcl`；17.4 `tclscripts\capPDFExport\tcl\capPdfUtil.tcl`。

## 2. 硬规则（违反即出错）

1. `[实测]` **对象式调用**：`$obj Method args`（self 隐含）；全局式 `DboClass_Method $obj args` 等价。写代码一律用对象式。
2. `[实测]` 方法**按继承分发**：`$design GetName` 可用，但 `DboDesign_GetName` 这个全局命令可能不存在。查存在性用 `catch {$obj Method}`，**不要用 `info commands DboX_Method`**。
3. `[实测]` 指针必须成对释放：`sMakeCString`→`sDeleteCString`、`sMakeCPoint`→`sDeleteCPoint`、`sMakeInt`→`sDeleteInt`、`sMakeBool`→`sDeleteBool`、`sMakeDboValueType`→`sDeleteDboValueType`；长脚本收尾用 `DboTclHelper_sReleaseAllCreatedPtrs`。
4. `[实测]` 迭代器用完必须 `delete_Dbo<X>Iter`（127 个，见 `iterators.md`）。
5. `[实测]` `SaveLib` 前必须 `DboSession_MarkAllLibForSave $sess $lib`，否则**返回 OK 但文件里什么都没有**（16.6 与 17.4 一致）。
6. `[实测]` `NewPackage` 之后必须 `$pkg NewDevice <designator> <position> <cell>`，否则重开库时 Package 里看不到 Part。
7. `[实测]` 任何"创建/写入"API 以**回读结果**为准，不以返回值为准（见 §3 假成功清单）。
8. `[实测]` 放置类命令失败是**抛异常**（例 `RuntimeError: Command Requires SchematicView`），必须 `catch`，不能查状态码。
9. `[原文]` 宿主命令只在 `Capture.exe` 会话存在：`RegisterAction` / `InsertXMLMenu` / `RefreshMenu` / `Place*` / `CapPdf*` 在 `tclsh` 里 `info commands` 为空。插件必须自检降级：`if {[llength [info commands RegisterAction]] == 0} { return }`。
10. `[实测]` 输出模板（HTML/JSON/日志）只用 ASCII：`tclsh` 按系统编码读脚本，源码里的中文会被双重编码成乱码；Tcl 注释里的中文无影响。
11. `[原文]` 事件注册用 `RegisterAction "_cdn*" ...`（保留名，~100 个，见 `host-event-hooks.md`）；自创名只用于自己的菜单动作。
12. `[实测]` 事务：`DboPageTransaction` 可用；保存链 `MarkAllLibForSave` + `SaveDesign`。
13. `[实测]` 类型名查询用 `DboValue_GetLogicalTypeName <0..16> <outCString>`；`GetEffectivePropValueType` 的 `ValueType&` 出参读不出值，`sCastPtr` 猜参数会崩进程。

## 3. 假成功清单（返回 OK 但没做事）

| API | 现象 | 正确做法 |
| --- | --- | --- |
| `SaveLib`（未标记脏） | 返回 OK，重开文件为空 | 先 `DboSession_MarkAllLibForSave` |
| `SetUserPropStringValue` | code=0，但 effective/user 都仍为空 | 改走 `SetEffectivePropStringValue`（它会同时建立本地覆盖） |
| `DboWire_NewName` | code=0，别名数与 net 名均未变 | 用宿主 `PlaceNetAlias x y name` |
| `CapPdfPrint`（裸调） | code=0，2–4 ms 返回，无文件（或 0 字节 `.ps`） | 走 `::capPdfUtil::printPdf $dir $file`（内部先 `setOptionValues` 再打印再 `printPdfFromPS`） |
| `capIsPrinterDriverAvailable`（无参） | 返回空串 | 必须带驱动名：`capIsPrinterDriverAvailable "OrCADPS_17.4"` → 1/0 |

## 4. 精确签名（逐字可用）

### 4.1 Dbo 关键方法

```tcl
$part GetEffectivePropStringValue  $nameC $outC     ;# outC 需 sMakeCString 预分配
$part SetEffectivePropStringValue  $nameC $valC
$part GetUserPropStringValue       $nameC $outC     ;# 实例本地覆盖，空 = 未覆盖
$part GetEffectivePropValueType    $nameC $vtPtr $intPtr $intPtr   ;# vt=sMakeDboValueType
$part NewSymbolPinScalar $st $nameC $pinType $startCPoint $hotCPoint 1 $number
$part NewDisplayProp     $st $nameC $locCPoint 0 $fontLOGFONT 48    ;# 48=颜色，不是字号
$part SetBoundingBox     $crect
$lib  NewPackage $nameC $st ; $lib NewCell $nameC $st ; $lib NewPart "$pkg.Normal" $st
$cell AddPart $part ; $part SetCellPtr $cell ; $part SetPackagePtr $pkg
$pkg  NewDevice $designatorC $position $cell $st
$wire GetPointCount $st ; $wire GetPoint $i $st      ;# 返回 CPoint*
$po   GetPointPosition ...                          ;# 亦可用
```

### 4.2 宿主放置（`Place*`，仅 GUI 会话）

```tcl
PlaceWire      x1 y1 x2 y2
PlaceBus       x1 y1 x2 y2
PlaceLine      x1 y1 x2 y2
PlaceRectangle x1 y1 x2 y2
PlaceEllipse   x1 y1 x2 y2
PlacePolyline  x1 y1 x2 y2      ;# 续点 PlaceNextPolylinePoint
PlacePolygon   x1 y1 x2 y2      ;# 续点 PlaceNextPolygonPoint
PlaceBezier    x1 y1 x2 y2      ;# 续点 PlaceNextBezierPoint
PlaceArc       x1 y1 x2 y2 x3 y3 x4 y4
PlaceJunction  x y
PlaceNoConnect x y
PlaceNetAlias  x y netAlias
PlaceBookMark  x y markName
PlacePicture   x y fileName
PlaceText      x1 y1 x2 y2 commentText
PlacePort      x y libName symbolName PortName
PlaceOffPage   x y libName symbolName OffPageName
PlacePower     x y libName symbolName PowerName
PlaceGround    x y libName symbolName GroundName
PlaceTitleBlock x y libName symbolName titleblockName
PlacePin       x y pinName pinType boolvalue5
PlaceBlock     x1 y1 x2 y2 libName viewName instName primitiveType
PlaceNetgroupBlock  x1 y1 x2 y2 sinstName NetgroupOwner
PlaceNetgroupPort   x y libName symbolName OffPageName NetgroupOwnerName
PlaceNetgroupOffPage/Power/Ground  x y libName symbolName OffPageName NetgroupOwnerName
PlacePart      x y libName pkgName device boolvalue6
PlacePartAddLib aLibName
PlacePartSelectLibIndex / SelectPartIndex / SelectDeviceIndex  aIndex
PlacePartSelectPartByNameAndLib pPartName pLibFullPathName   ;# 批处理首选
PlacePartGetLibIndex -> 0 ; PlacePartGetPartIndex -> -1 (未选)
PlaceCisDatabasePart aPartNumber
PlaceNetgroup (零参) -> RuntimeError: Command Requires SchematicView
PlaceNew / PlacePartEx -> No matching function（真重载）
```

### 4.3 宿主 PDF（`CapPdf*`，仅 GUI 会话）

```tcl
CapPdfSetOption lOptionName lOptionValue
CapPdfGetOption lOptionName
CapPdfPrint     lOutDir lOutFileName
CapPdfAddMarkStart pStartPtX pStartPtY pEndPtX pEndPtY pId pAttributeMarkType   ;# pId=文本或形状名；pAttributeMarkType: 0=仅包围盒 1=按形状名绘制
CapPdfAddMarkData  pName pValue
CapPdfAddMarkEnd
```

选项：`InstMode` `CreateNetBookMarks` `CreateRefdesBookMarks` `CreatePropertiesPdfFile` `LandscapeOrientation`（值一律 `"True"/"False"`）、`PaperSize`（**索引 0..69**，0=Default，3=Tabloid，9=A4）、`PostscriptDriver`（默认 `"Acrobat Distiller"`；本机 ini 值 `OrCADPS_17.4`）。

### 4.4 面板与事件

```tcl
::OrEntry<Feature>::capLaunchWidget   pStrClientId
::OrEntry<Feature>::capDestroyWidget  pStrClientId
::OrEntry<Feature>::InitDefaultDsnData pStrClientId
::OrEntry<Feature>::<Method> args...  pStrClientId    ;# clientId 恒为最后一个参数
RegisterAction <name> <enablerProc> <accel> <handlerProc> <helpText>
InsertXMLMenu [list [list <top> <sub>] "" "" [list "action" <label> "0" <action> <enabler> "" ""] ""]
RefreshMenu
```

### 4.5 JSON 工具（`orjson_*`）

```tcl
orjson_new "\5"        ;# 对象容器
orjson_new "\4"        ;# 数组容器
orjson_set_name  $node "key"
orjson_new_a / _f / _b / _i $key $value    ;# 字符串/浮点/布尔/整数，必须显式区分
orjson_push_back $parent $child
orjson_at     $arr $i
orjson_size   $arr
orjson_get    $obj $key         ;# 返回节点，必须 as_*
orjson_get_nocase $obj $key
orjson_as_string/_int/_float/_bool/_array/_node $node
orjson_parse  $str  / orjson_parse_unformatted $str
orjson_write  $node / orjson_write_formatted $node
orjson_encode64 $node / orjson_decode64 $b64
orjson_delete $node / orjson_free $node
```

### 4.7 DboTclUtils / 容器 helper（JSON 输出）

```tcl
set out [DboTclHelper_sMakeStdStr [DboTclHelper_sMakeCString ""]]   ;# std::string*，零参会报重载错误
DboTclUtils_sGetDesignPartPropertyJSON <design> <CStringSet> $out    ;# -> {"Pkgs":[...]}（样本空）
set p [DboTclUtils_GetPropertyBlockHierachy <design> <CString prop>];# -> 11.8KB BlockTree JSON，data[].refCount 是按值分布
set pfx [DboTclUtils_GetReferencePrefix <CString ref>]               ;# R101 -> "R"
set ref [DboTclUtils_GetReferenceFromID <design> <CString id>]       ;# 只 2 参，第 3 参报 Wrong # args
DboTclHelper_sGetConstCharPtr $out                                   ;# 读 std::string 正文（空串返回指针串）

# 以下四条 2026-12 实测（详见 dbolutils-json.md §5）
DboTclUtils_sGetTIPartsData <design> <tiVer> <modelVer> <osVer> <forumURL> <partsURL>
# 6 个参数都传**纯 Tcl 字符串**（传 CString* 会把指针名写进 JSON）；返回 std::string*
# -> {"TI_Installed_Version":"17.4","Model_Lib_Version":"","OS_Version":"","ForumURL":"","Parts":[]}

DboTclUtils_sGetSelectedPartPropertyJSON <design> <DboDWord occID> <CStringSet> <std::string&>
# arg2 是 **DboDWord（直接传整数）**；headless 下对所有 occ id 都返回 1、输出为空（依赖 GUI 选中态）

DboTclUtils_sFindSimilarPartBasedOnProp <design> <partInfoJSON CString> <propNameJSON CString> <CStringSet> <std::string&>
# arg4 是 CStringSet 不是 CString；传 {} / [] / 简单 JSON 均返回 -2（输入 schema 未知）

DboTclUtils_GetComponentsAndCountInJSON
# overloaded-C++，Tcl 侧 1..4 参 × {design,session,lib,page,sch,CString,int,CStringSet} 全部枚举
# 均 "No matching function" —— 17.4 的 Tcl 绑定不可调用

# 2026-12-16 第二批（详见 dbolutils-json.md §6/§7）
set p [DboTclUtils_GetDesignHierarchyInJSON <design>]               ;# 单参，返回 CString*；PS15 682 B，Name=DesignTree
set p [DboTclUtils_GetDesignHierarchyInJSONWithoutPages <design>]   ;# 587 B，Name=DesignTreeWithoutPages
set p [DboTclUtils_GetDesignFlatNetNameInJSON <design>]             ;# 9,539 B：Design.Occ.root.Pages.<P>.Wire[{ID,SchNetName,FlatNetName}]
set p [DboTclUtils_GetOptionStringCmdVal <CString name> <CString def>] ;# 必须传 CString 对象
DboTclUtils_sGetActiveDesignComponents <design> <CStringSet> <std::vector<std::string>> <CStringSet> <std::string&>
DboTclUtils_sGetDesignPartGroupByOccJSON <design> <CStringSet> <std::vector<std::string>> <std::string&>
DboTclUtils_sGetDesignPartGroupByMatchProp <design> <CStringSet> <CStringSet> <std::vector<std::string>> <std::string&>
# 以上三条在 PS15/HSD_FPGA 上 Parts=[]（签名确认、内容为空，疑似需 GUI 上下文）
DboTclUtils_sGetPartRefAllOccOfParts <design> <CStringSet> <CStringSet> <std::string&>
# ★ 调用直接崩溃 tclsh (0xC0000005)，不要调
DboTclBom_GetBOMJSON <design> "{}"          ;# OK 405 B；传非空 JSON 如 {"outputFormat":[...]} 会崩进程
DboTclHelper_sMakeStdVector ; sPushBackToVector $vec "纯字符串" ; sGetVectorSize ; sGetConstCharPtrFromVector $vec i
# vector 元素必须传纯 Tcl 字符串，传 CString* 会存入指针名
```

容器：`sMakeCStringSet` / `sInsertToCStringSet` / `sFindInCStringSet`（对已插入项返回 0，语义不明，别当布尔）/ `sDeleteCStringSet`；`sMakeStdVector` / `sPushBackToVector` / `sGetVectorSize` / `sGetConstCharPtrFromVector` / `sRemoveFromVector`；`sGetStringMap` / `sAddToStringMap` / `sGetStringMapData`。

**`signatures-17.4.csv` 对 `DboTclUtils_*` 的参数名/顺序不可信**（`sGetPartRefAllOccOfParts` 第 2 参实际是 CStringSet），必须逐位探测。

### 4.8 BOM 与网络追踪（实测，详见 `bom-net-tracing.md`）

**BOM**

```tcl
set p [DboTclBom_GetBOMOptionsJSON $design]   ;# JSON: DesignName / SelectionProps(52) / OutPutFormatProps(5) / Options{}
# OutPutFormatProps = Part Reference | Quantity | Part_Number | Manufacturer | Description
set p [DboTclBom_GetBOMJSON $design "{}"]      ;# 405 B；metadata/tableHeader/tableData；31 器件挤成 key "!!" 一个桶
# ★ 非空入参（如 {"outputFormat":[...],"keyProp":[]}）会 0xC0000005 崩进程，别手拼；先用 "{}" 或照 GetBOMOptionsJSON 结构
```

- 官方 BOM 写法在 `tclscripts/capCustomSamples/capGenerateBOM.tcl`：`$instOcc GetReference`、`GetPartInst`、`IsVariantPropMapEmpty` → `GetVariantProp`（occ 优先、再到 part inst）→ `GetEffectivePropStringValue`；`$design GetCISNotStuffedString` 判不贴装；属性 `"Part Number"` / `"Prep"`；递归 `GetRootOccurrence` → `NewChildrenIter $st $::IterDefs_INSTS` → `NextOccurrence` → `DboOccurrenceToDboInstOccurrence` → `IsPrimitive`。

**跨页网络**

```tcl
# 路 A（稳）：返回裸 Tcl 字符串（不是 CString*），但 JSON 有 trailing comma
set raw [DboTclUtils_GetDesignFlatNetNameInJSON $design]     ;# PS15 9.5KB / HSD 223KB
# 结构 Design.Occ.<occName>.Pages.<page>.Wire[ {ID,SchNetName,FlatNetName} ]
# 修复: raw.replace(/,(\s*[}\]])/g,'$1') 后 JSON.parse；HSD 17 页全部可读

# 路 B：设计级 flat net，必须先叫 IsFlatDesign 点火
$design IsFlatDesign $st                     ;# 不调则 NewFlatNetsIter 的 NextFlatNet 直接 NULL
set fit [$design NewFlatNetsIter $st]        ;# HSD 458 个 flat net：DDR3.RAS / DGND / 5V / 3.3V ...
$fn NewNetsIter $st → NextNet                ;# DGND 给 8 个子 net；但对返回的 DboNet 再调 GetSchematicNet/GetNetName 会崩(0xC0000005)

# 路 C：按页/按 wire（稳）
$wire GetNet $st → $net GetNetName $out ; $net GetOwner → DboPage (名字=页名) ; $net NewWiresIter $st
```

`DboDBQuery_*` 的 `std::string const &` 参数要 `sMakeStdStr` 造的 `std::string*`（纯字符串报 TypeError）；`sGetAllFlatNetsOfDesign $design` 在 headless 返回 `{"NETS":[]}`。

**2026-12-16 追加**

- BOM 入参边界：`{}` / `{ }` / `[]` 正常（404 B）；**任何带 key 的对象都崩**（`{"a":1}`、`{"outputFormat":[]}`、`{"outputFormat":[{"PropName":...}]}`、整份 options 回灌全 0xC0000005）；`DboTclBom_GetBOMJSON1` 永不崩但 11 种输入全返回空串。**GUI 复测（capAutoLoad 钩子在 Capture.exe 内）**：`{}` 仍 405 B 正常，6 种非空结构（大小写键、对象数组、两键都填）全部调用即崩 → 此安装上 BOM JSON 非空入参判定不可用。
- flat-iter `DboNet` 崩溃最小复现（HSD `DGND` 的 8 个子网，逐方法独立子进程）：`GetName`/`GetObjectType`(67)/`GetOwner`(DboPage，名字=DSN 全路径) 安全；**`GetNetName` 第 1 个就崩**；**`GetSchematicNet` 前 2 个返回 12/37、第 3 个返回野指针后崩**。
- `GetDesignFlatNetNameInJSON` 的 3,861 条 wire 里 **752 条没有 `FlatNetName`**（全是总线，如 `AD_DB[0..13]`、`DDR2[0..71]`），只剩 `SchNetName`——按 `FlatNetName` 聚合会漏总线。
- 样例脚本：`examples/net-page-index.tcl`（修 trailing comma 导出合法 JSON）+ `scripts/flatnet-index.mjs`（建 网络→页 索引）。HSD 实测：435 个 flat net、17 页、3,109 条标量 wire；跨页 top DGND(10 页/735 wire)、1.5V(5/178)、5V(5/91)、3.3V(5/32)。

**2026-12-16 第三批：net 侧对象遍历（按信号/按 wire）**

```tcl
# 每条都需 $st；出参 CString 读名字
$wire NewConnectedWiresIter $st            ;# 连通 wire 图：DGND wire → 4 条同网 wire
$net  NewPortInstsIter $st                 ;# NextPortInst：DGND → X1 的 20/4 脚（GetPinName/GetPinNumber；GetOwner→Reference=X1）
$net  NewGlobalsIter $st                   ;# NextGlobal：type 37，GetName=DGND；GetNetName 不存在
$net  NewOffPageConnectorsIter $st $::IterDefs_ALL   ;# ★必须带 flags；LVDS_CLKP1 → 1 个 offpage
$page NewOffPageConnectorsIter $st $::IterDefs_ALL   ;# FPGA_Top → LVDS_CLKP1/LVDS_CLKN1/PCIE[0..23]
$snet NewOffPageConnectorsIter $st         ;# ★只带 status，带 flags 报 Wrong # args argument 3
$net  NewNetAliasesIter $st                ;# DGND 0
```

- **总线**（`AD_DB[0..13]`）：wire→DboNet type 53；`IsBundleObject`=0、`HasBundleConnection`=0；`GetName` 空、`GetNetName` 有值；`GetSchematicNet`→type 73，`GetLocalNetName`=`AD_DB[0..13]_2107786`；`GetBusNets` 返回**裸 `DboPtrArray`（Tcl 无 `DboPtrArray_*` 命令，不可迭代）**；`snet NewNetsIter` 只 1 个成员（同名）。总线只能按 `[..]` 名称区分，成员展不开。
- **按名/按 ID 查 flat net 不通**：`GetFlatNetfrmName` / `GetFlatNetfrmId` 全 NULL；`GetFlatNetNamefrmId 80` 返回 CString 但读出空串 → 只能 `NewFlatNetsIter` 遍历。
- **flat net → 全设计引脚（2026-12-16）**：`$fn NewPortOccurrencesIter $st` → `NextPortOccurrence $st` → `GetPinName` / `GetPinNumber` / `GetRefPathName`（HSD DGND 共 **371** 个；refpath 形如 `X1/20`、`FPGA_PWM1/U50/PGND1`）。`$fn NewNetOccurrencesIter` 要**零参**（带 `$st` 报 `Wrong # args argument 2`）→ `NextNetOccurrence $st` 返回 DboNet（type 67）。`$po GetCanonicalName 1` → `@x.top(sch_1):ins1103781:\20\`（全小写，与 `DboDBQuery` 的 key 一致；`0` 是混合大小写 `@X.Top...`）；`GetPathName`=`X1/20`。样例 `examples/net-pin-index.tcl`（HSD 458 net / 2,572 pin）。
- **`DboDBQuery_sGetObjectsFromJSON`**：签名 `(std::string const&, std::string, std::map<std::string,std::string>&)`（第 1 参 `sMakeStdStr`，第 3 参 `sGetStringMap`）；传 PINS/NETS/PARTS JSON 返回 0、map 空——输入结构未明。
- **跨页 offpage 验证（LVDS_CLKP1，2026-12-16）**：JSON 索引里 3 页（`FPGA_Top`/`Clock`/`U400_5vfx30tff665A`）与对象级一致；`$net NewPortsIter $st` → `NextPort` 给**层级端口**（只有 U400 页有 1 个 `LVDS_CLKP1`）；`NewPortInstsIter` 同时含普通器件引脚与**层级块引脚**（`FPGA.`，`GetPinNumber` 为空）。
- **Capture 版本串**：`[DboTclUtils_sSetInterpAndGetPkgVersion [DboTclUtils_GetTclInterpreter]]` → `17.4.2019033 (4064022)`（返回纯 Tcl 字符串）。`EvalTCLCommand` 第 2 参是 `char*&`、`CreateJSONForProperties` 第 1 参是 `map<string,int>`，两者在 Tcl 侧都不可调；`ConvertDBObjectToSWIGId` 写回的是指针串不是数字 id。

### 4.9 属性枚举 / 会话设计（2026-12-16 实测）

```tcl
set st [DboState]
set it [$obj NewEffectivePropsIter $st]
set nm [DboTclHelper_sMakeCString]; set vl [DboTclHelper_sMakeCString]
set ty [DboTclHelper_sMakeDboValueType]; set ed [DboTclHelper_sMakeInt 0]
set rc [$it NextEffectiveProp $nm $vl $ty $ed]
while {[$rc OK] == 1} {
    set name  [DboTclHelper_sGetConstCharPtr $nm]
    set value [DboTclHelper_sGetConstCharPtr $vl]
    set editable [DboTclHelper_sGetInt $ed]
    set rc [$it NextEffectiveProp $nm $vl $ty $ed]
}
delete_DboEffectivePropsIter $it

$sess GetActiveDesign          ;# 打开设计前 NULL，$sess GetDesign 之后为 design
$sess NewDesignsIter $st       ;# DboSessionDesignsIter -> NextDesign $st -> delete_DboSessionDesignsIter
$sess GetDesignDataVersion     ;# 实测 4
```

- PS15 上属性数：PartInst **51**（PCB Footprint/Part_Number/Description/Reference/Name…）、Net **2**（Net Name、ID）、Design **31**（Name/Root View/Default * Font…）、Page **31**（Name、Page Number、Size、**X/Y-Coordinate Size=16500/11700**、border、Color…）。官方同款写法在 `capCommServerMethods.tcl::GetEffectiveProps`。
- **Occurrence 级**：`$instOcc NewEffectivePropsIter $st`（同 4 出参；`delete_DboInstOccurrenceEffectivePropsIter`）→ PS15 上 40~46 个属性（`REUSE_ID`、`Name`、`ID`、`Reference`、`Designator`、`Part Reference`、`Value`、`Primitive`…）；比 PartInst 的 51 个少库属性。`$instOcc GetReference $out` 直接取位号。
- **Variant**：对象级 `$obj IsVariantPropMapEmpty`（PS15=1）、`GetVariantProp $name $out`（=0）；CIS 级 `set cis [$design GetCISDesign $st]`→`$cis GetVariantCount`（0）、`$cis GetActiveVariant $out`（空）、`GetActiveBomVariantName $out`（空）；`$design GetOpenCISDesign` headless=NULL；headless 有 122 条 `CISDesign_*`（AddVariant/DeleteVariant/GetVariantNames/…）。**写**：`DboPartInst_AddVariantProp $pi $nmC $vlC` / `DboInstOccurrence_AddVariantProp $occ $nmC $vlC`（void；之后 IsVariantPropMapEmpty=0、GetVariantProp 返回 1）；`GetNextNewVariantProp $nmC $vlC $bNewFoundInt`（3 出参，返回 1）；`ClearVariantMap` 复位。**GetEffectivePropStringValue 不反映变体值**（写 Value=9999 后仍读 470k）。**CIS 级建变体**：`set arr [new_CSStringArray]` → `CSStringArray_Add $arr [mk "V1"]`（要 CString；纯字符串报 overloaded）→ `$cis AddVariant $arr`（arg2 是 `CSStringArray const&`，随后 `GetVariantCount` 0→1）→ `$cis SetActiveVariant [mk "V1"]`（要 `CString const&`）→ `$cis GetActiveVariant $out` = `V1`；`CSStringArray_GetCount` 返回 `INT_PTR*`（读不了）；`GetVariantNames` overloaded 无匹配。**持久化实测**：`AddVariant`/`AddVariantProp` 只改内存；`SaveDesign` 返回 DboState 且 `[$s OK]==1`、文件 201728→202240，但**重开后 GetVariantCount=0、GetVariantProp=0、IsVariantPropMapEmpty=1**（变体不落 .DSN）。`$cis ApplyActiveVariantPropsToCaptureParts`（零参，返回 0）之后 effective 仍是 470k。
- **选择集（只 Capture 宿主有）**：`GetSelectedObjects`（需 SchematicView，否则 `RuntimeError Command Requires SchematicView`）、`GetSelectedPMItems`、`SelectAll/SelectObject/SelectObjectById/SelectObjectByOccId/SelectBlock/SelectPMItem/UnSelectAll/UnSelectObject/ZoomSelection/capSetAreaSelect`；没有 `GetSelectedObject`/`GetSelectedPage`/`GetSelectedNet` 这些名字。

### 4.10 `DboDBQuery`（全设计 canonical 路径表，2026-12-16）

```tcl
DboDBQuery_sGetAllPinsOfDesign     $design  ;# ★ 必须先调它预热
DboDBQuery_sGetAllFlatNetsOfDesign $design  ;# -> {"NETS":[{canonical:"FlatNetName"}]}
DboDBQuery_sGetAllPartsOfDesign    $design  ;# -> {"PARTS":[{canonical:"RefDes"}]}
```

- 都返回 `std::string*`（`sGetConstCharPtr` 读，JSON 合法）；**不先调 Pins，NETS/PARTS 都返回空数组**（连调两次也空）。
- 规模：PS15 = 97 pins / 19 nets / 31 parts；HSD_FPGA = 2246 / 458 / 430。
- 样例：`{"@x.ps15(sch_1):ins649982:a":"R701.1"}`、`{"@x.ps15(sch_1):n650940":"N650940"}`、`{"@x.ps15(sch_1):ins650600@fc_passive.\\cap_v.normal\\(chips)":"C702"}`；canonical 路径全小写、含层级 `\power supply\` 段。
- 不可调：`sGetAllPinsOfFlatNet` / `sGetAllPinsOfPart` / `sFindFlatNetFromCanonicalName`（overloaded 无签名）；`sGetAlternateNetName` 要 `DboFlatNet*`、`sGetAlternatePartName` 要 `DboInstOccurrence*`、`sGetAlternatePinName` 要 `DboInstOccurrence*`+`DboPortOccurrence*`。

### 4.11 写 API 与 `DboState` 诊断（2026-12-17）

- 很多 `New*`/`Set*` 返回 `DboState`，**不抛 Tcl 异常**；判失败要读：`$s OK`（0）/ `$s Failed`（1）/ `$s Code`（如 1071）/ `$s Severity`（2=Error）+ `$s Message $outCString`（`sMakeCString` 出参）。
- `DboWire_NewName $w $nameC $CPoint $LOGFONT $rotation $color`（self + 5 参，14 参 LOGFONT 用 `sMakeLOGFONT`）→ DboState；headless 实测失败 **Code=1071、`ERROR(ORDBDLL-1071): There must be a visible source for the net name.`**（原点/线中点都试过，wire 的 GetNetName 不变、aliases=0）→ headless 不能给网络命名；Capture 内用宿主 `PlaceNetAlias`。
- `DboWire_NewJunction $w $CPoint` → DboState；2026-12-24 已验证 **OK=1 Failed=0 Code=0 Severity=0**，同会话 `$page GetWireAtJunction $cp $st` 由 NULL 变 `DboWire*`（type 20），页面 wire 数/点数不变；SaveDesign 重开后又是 NULL。
- `DboPage_NewWireScalar` / `DboSchematic_NewPage` 等均 overloaded 且官方调用数 0：试过 `(page, CPoint*, CPoint*)`、`(page, CPoint*, CPoint*, DboState)`、`(page, int×4)`、`(page, int×4, DboState)`、`(page)`、`(page, CP, CP, int)` 与 `(sch)`/`(sch, str)`/`(sch, CString)`/`(sch, str, DboState)` 全部 `No matching function` → Tcl 侧无可调用签名；headless 建线/建页用不了，Capture 内走宿主命令或 GUI。
- **几何点/区域查询（可用，2026-12-17）**：`$page NewWiresAtPointIter $CPoint $st` → `NextWire $st`；`NewWiresInAreaIter $CRect $st`（`sMakeCRect 0 0 3000 3000`）→ `NextWire`；`NewObjectsAtPointIter $CPoint $st` → `NextObject`；`NewConnectivityObjectsAtPointIter` 同。PS15 点 (1010,570) 返回 1 wire + 2 objects（类型 20=`WIRE_SCALAR`、16=`PORT_INSTANCE_SCALAR`）。迭代器 `delete_DboWiresAtPointIter` / `delete_DboWiresInAreaIter` / `delete_DboPageObjectsAtPointIter` / `delete_DboConnectivityObjectsAtPointIter`。
- **页面/原理图查询（2026-12-17）**：`$page GetWireCount $st` → 158；`DboSchematicPageNamesIter` 第 1 次 `NextName $st` 返回纯字符串，**第 2 次调用崩 0xC0000005**（HSD 多页同样）→ 列页名用 `NewPagesIter → NextPage → GetName`；`$sch GetLowestPageNumberFromDboNets $snet` → 0（PS15）；`DboPage_IsValidNetName` 是全局命令（无 self；要 CString&），对 ""、"A B"、"5V" 全返回 1（不能当校验）；occurrence：`GetReference`/`GetPathName`=R701、`GetPartInstNameForCanonicalPath`=INS649982、`GetReferenceDesignator`=R701。
- **页面尺寸/TitleBlock（2026-12-17）**：`$page GetPageWidth`=16500、`GetPageHeight`=11700、`GetPinToPin`=100、`GetDocUnitsPerInch`=100.0、`GetPinToPinScaleFactor`=1.0；`GetSize $st` 返回 CSize*（`sGetCSizeX/Y`）；`GetSizeName $out` → out=`Custom`、返回 DboState；`GetPageSizeInfo` 要 4 个参数；`SetPageWidth 20000` / `SetPageHeight 15000` 同会话生效（回读 20000/15000）；`GetTitleBlock 0 $st`/`1 $st` 在 PS15 都 NULL。**SaveDesign 回读警告**：`SaveDesign` OK=1、文件确实被写（201728→202240 字节、字节里含改后的 `CHANGED_999`），但**重新 `GetDesign` 打开后读到的还是旧值/旧页面尺寸（470k / 16500×11700）** → headless 不能靠重开回读来验证保存。
- **页面 getter 批量 + Schematic 级（2026-12-17）**：`GetPageNumber $st`=2、`GetCommentGraphicCount`=4、`GetGlobalCount`=18、`GetPortCount`=6、`GetWireCount`=158、`GetPartInstCount`=31（带/不带 $st 都行）、`GetLabelColor`=48、`GetBorderDisplayed/Printed` 等=1；`GetDocUnits` 零参→CSize*（带 $st 报 No matching）；`GetTransactionCount` 零参（带 $st 报 Wrong # args）；`GetWiresList`→裸 DboPtrArray（Tcl 读不了）；`GetLabelFont $lf`（out LOGFONT*）→DboState。Schematic：`$sch GetName $out`、`GetPageCount $st`=1；`NewInstsIter $st`（前 5 type=12 DRAWN_INSTANCE）、`NewGlobalsIter $st`=12、`NewOffPageConnectorsIter $st` / `NewPortsIter $st`（必须带 $st，只传 sch 报 No matching；Top 上 0 个）、`NewChangedPagesIter $st`=1。
- **按 id/名反查 + Design 杂项（2026-12-17）**：`$page GetWire <id:int> $st`→DboWire（649924→netname N649924）；`$page GetPartInst <id:int> $st`→DboPartInst（650852；CString 名字对 "R754" 返回 NULL）；`$sch GetNet [mk "N649924"] $st`→DboSchematicNet（纯字符串/int 都会 No matching）；`$d IsFlatDesign $st` PS15=1 / HSD=0（是否平面设计）；`GetRootName $out`="PS15"；`HasBoardNetlistGenerated`=1；`LimitExceededNets`=0；`GetModifiedFlatNets`→`std::map<unsigned long,int>*`（Tcl 读不了）。
- **页面其余 getter（2026-12-17）**：`GetLastTransactionNumber`（零参）=0；`GetLabelState 0/1`=-1；`GetOffPageConnectorFromID 0`=NULL；`GetConnectionCount $CPoint $st`=2（wire 端点）；`GetConnection $CPoint`→`DboConnection*`；`GetWireAtJunction $CPoint $st`→NULL（非 junction 点）；`GetPartInstFromSch` 要 CString（纯串 TypeError）、`"R754"` 返回 NULL；`$d GetNetOccurrence`（overloaded）无参/`$st`/CString 全 `No matching` → 不可调。
- **DboConnection / 内部名 / ByRef（2026-12-17）**：`$page GetConnection $cp` 返回 `_..._p_DboConnection` 裸指针，不是 Tcl 对象（`$conn GetObjectType` 报 invalid command name）；`$page GetPartInst [mk "INS649982"] $st` 要用**内部 partinst 名 `INS…`**（位号 `R754` 返回 NULL）；`$d GetNetOccurrenceByRef [mk "N649924"] "/" 0 $st` → `DboNetOccurrence`，`GetNetName $out`=N649924（第 2 参要 CString；bPhysical 0/1 均可；canonical 路径返回 NULL）。
- **DboNetOccurrence（2026-12-17）**：`$no GetPathName`/`GetRefPathName` 返回纯字符串（`N649924` / `DDR3.RAS`；也有 CString 出参 overload 返回 DboState）；`GetIdPathName`=`0/135`；`GetDepth $st`=1；`GetSchematicNetId $st`=9935652；`GetFlatNet $st`→DboFlatNet*；`GetNet $st`→DboSchematicNet*；`GetCanonicalName 0`=`@X.PS15(sch_1):N649924`、`1`=`@x.ps15(sch_1):n649924`（全小写，与 `DboDBQuery_sGetAllFlatNetsOfDesign` 的 key 一致）。`GetDepth`/`GetSchematicNetId`/`GetFlatNet`/`GetNet` 都要带 `$st`（不带报 `Wrong number of arguments ... argument 2`）。
- **NetOccurrence 其余 + InstOccurrence（2026-12-17）**：`$no GetSchematic $st`→DboSchematic*；`$no GetInstance $st`→DboBaseObject* type **72**=`SCHEMATIC_NET_SCALAR`；`$no GetDeletedNet $st`→NULL；`$no NewEffectivePropsIter $st` 4 个属性（Line Width=Default、Color=Default、Name=N649924、Line Style=Default）；`$no GetEffectivePropStringValue "Net Name" $out`→N649924。**InstOccurrence**：`GetPathName $out`→R701（无出参 `No matching`）、`GetRefPathName $out`→R751、`GetDepth $st`=1、`GetInstance $st`→type **13**=`PLACED_INSTANCE`。**InstOccurrence 其余（2026-12-17）**：root `GetObjectType`=66（`INST_OCCURRENCE`）、`GetOwner`→DboDesign（4）、`GetParent`→DboBaseObject；child：`GetId $st`=29、`GetIdPathName $out`=`0/29`（无出参 `No matching`）、`GetHierPathName $out`=""、`GetImplementationName $out`="PS15"、`GetDesignator $out`=""、`GetPartValue $out`="10"、`GetPathNameNumber $out`="R701."（带 $st 报 No matching）、`GetInstChildrenCount $st`=0、`HasChildren $st`=1（无 `$st` 报 `Wrong number of arguments ... self`）、`IsPrimitive $st`=1、`IsRecursive $st`=0、`GetContents $st`=NULL、`GetPartInst $st`→DboPartInst*、`GetEffectivePropStringValue "Value" $out`=10。**Occurrence 导航 + 位号差异（2026-12-17）**：`$oc GetSchematic $st`→DboSchematic*；`GetInstOccurrenceByRef/ByName/ByHierPath` 用位号 `"R701"` 全部返回 NULL（参数要求未知）；`GetNetOccurrence`/`GetTitleBlockOccurrence`/`GetOffPageOccurrence` 零参全 `No matching`。⚠ 首个 child occurrence：`GetReference`/`GetPathName`=`R701` 但 `GetRefPathName`=`R751`；`$oc GetPartInst $st`（id 649992）的 `GetReference`/`GetReferenceDesignator`=`R751`、`GetPartValue`=`10`；而 page `NewPartInstsIter` 首件是 id 650852（R754, 470k）。**不要假设 occurrence 的 Reference 与 PartInst 的 Reference 相同。**
- **`DboPartInst` 引脚/内容 getter（2026-12-17）**：`GetPinCount $st`=2；`GetPin 0 $st`→DboPortInst（type 16，`GetPinName`=A、`GetPinNumber`=1）；`NewPinsIter $st`→`NextPin`（2 个，DboPartInstPinsIter）；`GetPinByPinName [mk "A"] $st` / `GetPinByPinNumber [mk "1"] $st` / `FindPinByPinName [mk "A"] $st` 都要 **CString**（纯字符串 → `TypeError ... argument 2 of type 'CString &'`）→ DboPortInst；`CountPinsWithName [mk "A"]`=1；`GetDefiningPart $st`→DboLibPart*；`GetContents $st`=NULL；`GetContentsViewType $st`=5；`GetContentsLibName/ViewName $out` 空；标志（都带 `$st`）IsPrimitive=1、GetIsPrimitive=1、IsNetlistIgnore=0、IsPSpiceOnly=0、GetPinNamesAreVisible=0、GetPinNumbersAreVisible=0、GetPowerPinsAreVisible=0、GetPinNamesAreRotated=1。
- **图形实例几何（2026-12-17）**：`$pi GetLocation $st`→CPoint*（x=980,y=340）；`GetRotation $st`=0；`GetMirror $st`=0；`GetName $outCString`=INS650842（返回 DboState；传 `$st` 报 `TypeError ... argument 2`）；`GetBoundingBox`（**零参**）→CRect*（传 `$st` 报 `Wrong # args ... argument 2`），`sGetCRectTopLeft/BottomRight`→CPoint*（TL x=975）；不存在 `GetBBox`。
- **DboLibPart + GetExtendedText（2026-12-17）**：`$pi GetDefiningPart $st`→DboLibPart*（type **24**=`LIBRARY_PART`）；`GetName $out`=`RES_H.Normal`（带 `$st` 报 TypeError arg2）、`GetReference $out`=`R`、`GetReferenceDesignator $out`=`R?`、`GetPartValue $out` 为空；`DboState GetExtendedText` 零参→`CString*`（`sGetConstCharPtr` 读，实测常为空串，即便 SaveDesign OK=1）。
- **会话级新建（2026-12-24，headless 可行）**：`$sess CreateDesign [mk "path/NEW.DSN"] $st` → 空 DboDesign（type 4）：views=0、GetRootOccurrence/GetRootSchematic=NULL、`HasRootOccurrence`（零参）=0、IsDesignInOccurrenceMode=0；`$sess SaveDesign $d` OK=1，磁盘 6144B OLE + `.DSNlck`；重名返回 NULL 且 `$st` Code=1035 Severity=2 Message `ERROR(ORDBDLL-1035): A Design with this name already exists`；**对空设计 `IsFlatDesign` → 0xC0000005 崩溃**；相对名会落到 cwd 且写出无扩展名文件。`$sess SaveDesignAs $d [mk "out.DSN"]`（**2 参、不带 $st**）→ OK=1 写出文件；3 参 No matching。`$sess CreateLib [mk "path/L1.OLB"] $st` → DboLib（type 5，packages=0/symbols=0）；`MarkAllLibForSave $lib` + `SaveLib $lib` → OK=1 写出 5120B OLB + `.OLBlck`。`DboWire`：GetPointCount=2、GetStartPoint/GetEndPoint→CPoint*、GetStart/GetEnd→DboConnection*、GetLineStyle=5/GetLineWidth=3/GetColor=48、GetBoundingBox（零参或带 $st 均可）→CRect*、GetNetAliasArray/GetDispPropArray→DboPtrArray、GetCreatedByDB=0、GetDisplayPropsPermitted=1、GetPointPosition=0、AreConnectionsAbuttingAtPoint=0、GetConnection 0→DboConnection*。
- **库持久化成功 + Design 级 occurrence 反查（2026-12-24）**：`$lib NewPackage [mk "PKG1"] $st` → `DboPackage`（type 31，GetName=PKG1）；`MarkAllLibForSave $lib` + `SaveLib $lib` OK=1（L2.OLB 5632B + .OLBlck）；`RemoveLib $lib` OK=1；`GetLib [mk path] $st` 重开后 `NewPackagesIter→NextPackage` 有 **1 个 PKG1** → 库的保存-重开回读正常。`$d GetInstOccurrenceByRef [mk "R754"] "/" 0 $st` → DboInstOccurrence（GetReference=R704、GetRefPathName=R754）；`[mk "R751"]` → GetReference=R701、GetRefPathName=R751；`"R701"` → NULL；`GetInstOccurrenceByName` 全 NULL。**pathname 匹配的是 GetRefPathName**。`GetOccurrence 0/29`、`GetOffPageOccurrence 0`、`GetTitleBlockOccurrence 0` 都 NULL。
- **DboWire 谓词 + 样式 setter（2026-12-24）**：首条 wire（竖线）`IsHorizontal $st`=0、`IsVertical $st`=1、`IsNonOrthogonal`=0、`IsZeroLen`=0、`IsGlobal`=0、`IsBundleObject`（零参）=0、`IsBoundingBoxDirty`（零参）=1、`PointOnWire $cp`（端点）=0、`JunctionOnWire $cp`=-1、`PointIsJunction $cp $st`=0、`NewJunctionsIter $st`→DboWireJunctionsIter。`SetLineStyle 0` / `SetLineWidth 10` / `SetColor 2` 返回 DboState，**同会话回读 0/10/2 生效**；SaveDesign OK=1 后重开又是 5/3/48（save/reopen 回读失效，同前）。
- **新建库内 NewCell/NewPart（2026-12-24）**：`$lib NewCell [mk "CELL1"] $st` → DboCell（type 6，GetName=CELL1）；`NewPart [mk "PART1"] $st` → DboLibPart（type 24，GetName=PART1）；`NewPackage [mk "PKG1"] $st` → DboPackage（type 31，PKG1）；`SaveLib` OK=1 后重开 L3.OLB：`NewCellsIter→NextCell`=0、`NewPartsIter→NextPart`=0、`NewPackagesIter→NextPackage`=1 → **裸 NewCell/NewPart 不落入重开的库**（可能需 DboLib_SaveCell/SavePart 或挂进 package，未验证）。

### 4.6 符号编辑器（XML 往返，改已有封装的最短路径）

```tcl
::OrEntrySymbolEditorConfig::GetPackageXmL   $libPath $pkgName $encodeBase64 "hostedClientId"
::OrEntrySymbolEditorConfig::savePackageData $lib $pkgName $newXml "hostedClientId"
::OrEntrySymbolEditorConfig::GetSymbolXmL    $libPath $symbolName $encodeBase64 "hostedClientId"
::OrEntrySymbolEditorConfig::RunCommand      $jsonCmd "hostedClientId"
::OrEntrySymbolEditorConfig::initialize      $lib $pkg $mode $type $dkDoc "hostedClientId"
```

## 5. 报错文本 → 含义（探测与调试通用）

| 报错 | 含义 | 处置 |
| --- | --- | --- |
| `Wrong number of arguments :<cmd> a b c  argument N` | 参数名齐全，arity = 名字个数 | 直接按名字填参 |
| `TypeError in method 'X', argument N of type 'T'` | 第 N 参类型是 `T` | 按类型造对象（`CString&`→`sMakeCString`，`int&`→`sMakeInt`，`DboValue::ValueType&`→`sMakeDboValueType`） |
| `No matching function for overloaded 'X'` | 真重载，类型不匹配即失败 | 只能找官方调用点或按用途试参 |
| `RuntimeError: Command Requires SchematicView` | 当前没有原理图视图 | 先打开页；放置类前必须 `catch {GetActivePage}` |
| `Demo Limit Exceeded` | PSpice 演示限制 | `capPdfUtil::printPdf` 会弹 ORDBDLL:1232 消息并返回空 |
| `invalid command name "CapPdf..."` | 走错会话（headless） | 只在 Capture 内调 |
| `can't read "x": no such variable` | Tcl 侧 `$x(...)` 被当成数组下标 | 用 `${m}` 或加空格 |

## 6. 决策表

| 需求 | 选择 | 依据 |
| --- | --- | --- |
| 批量新建符号 | Dbo（`NewPackage/NewCell/NewPart/NewDevice/NewSymbolPinScalar`） | 可 headless |
| 批量改已有封装 | `GetPackageXmL` → 改 XML → `savePackageData` | `[原文]` 面板 API |
| 加网络标签 / 页间连接符 / 端口 | 宿主 `PlaceNetAlias` / `PlaceOffPage` / `PlacePort` | Dbo 无对应能力 |
| 改属性 | `SetEffectivePropStringValue` + 回读 | 会同时建立本地覆盖 |
| 对齐/分布 | 会话内用 `::capObjectAlignment::*`（含 `ConvertDocToUser`）；无宿主时自算包围盒 | `[原文]` |
| 导出 PDF | `::capPdfUtil::printPdf $dir $file`（需 GS 充当 PS→PDF） | `[原文]`+`[实测]` |
| 导出 BOM | `DboTclBom_GetBOMJSON`（读）+ `CNewBOm_*`（改结构） | `[实测]`/`[实测清单]` |
| 写面板 | `package require orPrmDesigner` + `::OrEntry<F>::capLaunchWidget "hostedClientId"` | `[原文]` |
| 页面 → 数据 | Dbo 迭代器（`NewPartInstsIter`/`NewWiresIter`/`GetPoint`） | `[实测]` |

## 7. 明确未验证（禁止当事实输出）

- `[未知]` `CapPdfAddMarkStart` 第 6 参的**枚举名**（0/1 的实际用法已由 18 个调用点解出：0=仅包围盒，1=按第 5 参的形状名绘制；具体常量名未暴露）。
- `[未知]` `PlacePart` 第 6 参语义（先按 0 用）。
- `[未知]` `PlaceNext*Point` 续点坐标是绝对还是相对。
- `[部分解决]` `DboValue::ValueType` 枚举：编号与 LogicalType 同一套（0 String / 1 Long / 2 Integer / 3 Boolean / 4 Color / 5 Font / 6 Time / 7 Pin Type / 8 Line Style / 9 Line Width / 10 Fill Style / 11 Hatch Style / 12 Rotation / 13 Primitive / 14 Implementation / 15 Display Type / 16 Invalid），用 `DboValue_GetLogicalTypeName $n $out` 取名；但那个 `ValueType&` 出参**只写不读**（`sGetInt` 无值）。**`sCastPtr` 猜参数会让进程崩溃，别赌。**
- `[未知]` `CNewBOm_*` / `CVariant_*` / `CDiff*` / `orExprEval` 的参数表（零调用点，需 `--probe-bom` 真机探）。
- `[未知]` `DBXMLWriter_*` 的 XML 结构（可用 `cap2xml.exe` 旁路研究，需 license）。
- `[未知]` 22.1+ 版本行为（只在 16.6/17.2/17.4 上实测过）。
- `[未知]` `orjson_new "\5"/"\4"` 之外的类型标记（只见过这两种）。

## 8. 可运行入口

| 目标 | 文件 |
| --- | --- |
| OLB 全量索引 | `examples/batch-olb-index.tcl` |
| 建符号 | `examples/build-symbol.tcl` |
| OLB → JSON | `examples/stream-olb.tcl` |
| 设计层级 / 单页 / 浏览器 | `examples/hier-tree.tcl` / `page-stream.tcl` / `design-browser.tcl` |
| 批量改属性 | `examples/safe-edit-prop.tcl` / `bulk-edit-csv.tcl` |
| 对齐分布 | `examples/align-objects.tcl` |
| 批量放置 | `examples/place-from-csv.tcl` |
| 导出 PDF | `examples/export-pdf.tcl` |
| 插件骨架 | `examples/plugin-skeleton.tcl` |
| 导出宿主人面 | `scripts/export-host-commands.tcl`（`--probe-place` / `--probe-pdf` / `--probe-bom`） |

## 9. 官方使用度（决定先看哪个 API）

`[实测]` 扫描 564 个官方 `.tcl`，2,217 个唯一 Dbo 方法名里**只有 338 个真的被用过**；292 个类里 **50 个零使用**。

调用次数（`official-usage.tsv` 的 `official_calls` 列）Top：

| 方法 | 次数 | 同名声明的类数 | 可信度 |
| --- | --- | --- | --- |
| `Failed` | 240 | 1 | 真实（只有 `DboState`） |
| `GetOptionString` | 121 | 1 | 真实 |
| `Update` | 113 | 1 | 真实 |
| `GetName` | 185 | **18** | 高估（多类共用名） |
| `GetEffectivePropStringValue` | 109 | 2 | 基本可信 |
| `GetObjectType` | 86 | 3 | 基本可信 |
| `Create` | 80 | 1 | 真实 |
| `GetBoundingBox` | 79 | 3 | 基本可信 |
| `OK` | 61 | 1 | 真实 |
| `WriteToStatusBar` | 53 | 1 | 真实 |
| `NextPage` / `NextView` | 41 / 35 | 1 | 真实 |

用法：`shared_by_classes > 1` 表示该名称被多个类共用，计数不能归因到单个类；`shared = 1` 的计数可信。据此判断"这个 API 官方走不走得通"比看文档描述更硬。

数据文件：[`official-usage.tsv`](official-usage.tsv)（3,941 行：command / class / method / official_calls / shared_by_classes / **call_sites**——每条给最多 3 个 `文件:行号` 定位）；逐类版本见 [`classes/`](classes/README.md) 每个文件里的 `official` 与 `shared` 两列。要看官方怎么调某个方法，直接跳 `call_sites`。
