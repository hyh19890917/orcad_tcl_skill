# `DboDBQuery`：全设计查询（canonical 路径 ↔ 名称）实测

`DboDBQuery` 家族能给"数据库式规范路径（canonical DB path）→ 元件/引脚/网络名"的映射表。17.4 headless 实测结果（PS15 = 1 页 31 器件；HSD_FPGA = 17 页 440 器件）。

## 1. 三个核心调用（都必须先喂 `$design`）

```tcl
DboDBQuery_sGetAllPinsOfDesign      $design   ;# -> {"PINS":[{canonical: "Ref.Pin"}, ...]}
DboDBQuery_sGetAllFlatNetsOfDesign  $design   ;# -> {"NETS":[{canonical: "FlatNetName"}, ...]}
DboDBQuery_sGetAllPartsOfDesign     $design   ;# -> {"PARTS":[{canonical: "RefDes"}, ...]}
```

- 返回值是 `std::string*`，**用 `DboTclHelper_sGetConstCharPtr` 读正文**；JSON 合法（可直接 `JSON.parse`）。
- 规模实测：

| 设计 | Pins | NETS | PARTS |
| --- | --- | --- | --- |
| PS15（平面 1 页 / 31 器件） | 97 条，4001 B | 19 条，717 B | 31 条，2267 B |
| HSD_FPGA（层级 17 页 / 440 器件） | 2246 条，202703 B | 458 条，18554 B | 430 条，49053 B |

## 2. ★ 调用顺序坑：必须先调 `sGetAllPinsOfDesign` 预热

实测（全新 session，PS15）：

| 顺序 | `NETS` | `PARTS` |
| --- | --- | --- |
| 直接调 `sGetAllFlatNetsOfDesign` | `{"NETS":[]}`（空） | — |
| 直接调 `sGetAllPartsOfDesign` | — | `{"PARTS":[]}`（空） |
| **先调 `sGetAllPinsOfDesign`，再调后两者** | 19 条（有数据） | 31 条（有数据） |

对 `sGetAllFlatNetsOfDesign` 连调两次也仍是空（不是"第一次空第二次有"），**触发预热的是 `sGetAllPinsOfDesign`**。HSD 同理：先 Pins → NETS 458 条、PARTS 430 条。

## 3. JSON 形状与 canonical 路径样例

```json
{"PINS":[{"@x.ps15(sch_1):ins649982:a":"R701.1"},{"@x.ps15(sch_1):ins649982:b":"R701.2"}, ...]}
{"NETS":[{"@x.ps15(sch_1):n650940":"N650940"},{"@x.ps15(sch_1):n649924":"N649924"}, ...]}
{"PARTS":[{"@x.ps15(sch_1):ins650600@fc_passive.\\cap_v.normal\\(chips)":"C702"}, ...]}
```

层级设计（HSD_FPGA）里的 canonical 路径带层级段：

```
@x.top(sch_1):\power supply\@x.\01_switch_reg\(sch_1):ins9903883:m   -> "C11.2"
@x.top(sch_1):\ddr3.ras\                                               -> "DDR3.RAS"
@x.top(sch_1):\ddr2 on board memory\@x.\07_ddr2\(sch_1):ins6404475@passive.\cap_v.normal\(chips) -> "C503"
```

- 路径是**全小写**的（`\power supply\`、`\ddr2 on board memory\`），反斜杠在 JSON 里写成 `\\`；
- 值是人读形式：引脚 → `RefDes.PinNumber`；网络 → 展平网络名（与 `GetDesignFlatNetNameInJSON` 的 `FlatNetName` 一致）；器件 → 位号。

## 4. 其它 `DboDBQuery` 成员（实测）

| 命令 | 实测 |
| --- | --- |
| `sGetAllPinsOfFlatNet` / `sGetAllPinsOfPart` / `sFindFlatNetFromCanonicalName` | **overloaded，无可用签名**：`(design, 字符串)`、`(design, std::string)`、单参、零参全部 `No matching function for overloaded` → Tcl 不可调 |
| `sGetAlternateNetName $x` | arg1 需要 `DboFlatNet*`（传字符串 TypeError） |
| `sGetAlternatePartName $x` | arg1 需要 `DboInstOccurrence*` |
| `sGetAlternatePinName $a $b` | arg1 `DboInstOccurrence*`、arg2 `DboPortOccurrence*` |
| `sGetCurrentTime` | 零参可用，返回 `_…_p_UINT` |
| `sGetDesign <std::string*>` | 传 `sMakeStdStr` 也返回 NULL（headless） |
| `sGetFlatNetJSON <std::string*> <std::string*>` | 返回 `{"FLATNET":[{"_…_p_CString":"_…_p_CString"}]}` —— 值是指针名，参数形态不对，别用 |
| `sGetObjectsFromJSON <std::string> <std::string> <map>` | 实测签名：第 1 参 `std::string const&`（要用 `sMakeStdStr`）、第 2 参 `std::string`、第 3 参 `std::map<std::string,std::string>&`（用 `sGetStringMap` 造）。传 PINS/NETS/PARTS 的 JSON 进去返回 0 且 map 为空（需特定输入结构，未明） |

## 5. 用途

- 要拿整张设计的 **canonical 路径 → 位号/展平网络名/引脚名** 表：`sGetAllPinsOfDesign` 一次（预热）→ 另两个各一次；
- 与 `GetDesignFlatNetNameInJSON` 对照：DBQuery 的 `NETS` 只给"canonical 路径 → 展平名"，是设计数据库里的对象索引；JSON 版给每根 wire 的 `ID/SchNetName/FlatNetName`。二者配合可把 canonical 路径映射回具体 wire/pin；
- 层级设计里 canonical 路径是全小写的层级路径，寻找目标对象时注意转义反斜杠。
