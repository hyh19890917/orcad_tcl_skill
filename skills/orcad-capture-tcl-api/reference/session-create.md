# 会话级新建（CreateDesign / SaveDesignAs / CreateLib）+ DboWire 补充实测

17.4 headless，2026-12-24；测试在临时目录 `C:\Users\Admin\AppData\Local\Temp\var15k\` 下做。

## 1. `DboSession_CreateDesign`（overloaded，唯一可调形式 `(CString, DboState)`）

```tcl
set d [$sess CreateDesign [mk "C:/Users/Admin/AppData/Local/Temp/var15k/NEW1.DSN"] $st]
# -> _..._p_DboDesign (GetObjectType = 4)
```

- 参数形状实测：`()` / `("str")` / `([mk "str"])` 都 `No matching function`；`([mk name] $st)` 成功。
- 相对名 `"T1"` 也行：`GetName $out` → `<CWD>\T1`（cwd 路径，大写），`SaveDesign` 会在 cwd 写出一个**没有扩展名**的 `T1`（6144 B，OLE 复合文档 magic `d0 cf 11 e0 a1 b1 1a e1`）→ 建议一律给完整路径。
- 新建的空设计刚创建时：
  - `$d NewViewsIter $st $::IterDefs_SCHEMATICS` → `DboLibViewsIter`，**views = 0**
  - `$d GetRootOccurrence $st` → `NULL`；`$d GetRootSchematic $st` → `NULL`
  - `$d HasRootOccurrence`（**零参**）→ `0`（带 `$st` → `Wrong # args ... argument 2`）
  - `$d IsDesignInOccurrenceMode $st` → `0`
  - `$d GetName $out` → 全路径（大写）
- `$sess SaveDesign $d` → `DboState` `OK=1 Failed=0 Code=0 Severity=0`；磁盘写出 **6144 B 的 .DSN** + 同目录 `NEW1.DSNlck`（16384 B）。
- 重开：`$sess GetDesign [mk "path/NEW1.DSN"] $st` 返回 DboDesign，同样 views=0、RootOccurrence NULL（空设计就是空）。
- 重名冲突：`CreateDesign` 返回 `NULL`，`$st`：`Failed=1 Code=1035 Severity=2`，`Message` = `ERROR(ORDBDLL-1035): A Design with this name already exists`。
- ⚠ **对刚创建的空设计调 `$d IsFlatDesign $st` → tclsh 0xC0000005 崩**（不要对空设计调；加载的 PS15/HSD 正常返回 1/0）。
- 目前**没找到**给空设计加 view/schematic/page 的 Tcl 可调入口（`DboSchematic_NewPage` 之前已证明 overloaded 不可调；`DboDesign` 也没有 New/Add/Create 视图的方法）→ CreateDesign 只能产出空壳 .DSN。

## 2. `DboSession_SaveDesignAs`（overloaded）

```tcl
set s [$sess SaveDesignAs $d [mk "C:/.../SA_OUT2.DSN"]]
# -> DboState OK=1 Failed=0 Code=0 Severity=0；写出 6144 B + SA_OUT2.DSNlck
```

- 可调形式是 **2 参 `(design, CString path)`，不带 DboState**；
- `$sess SaveDesignAs $d [mk path] $st` 和 `$sess SaveDesignAs [mk path] $st` 都 `No matching function`。

## 3. `DboSession_CreateLib`（`$sess CreateLib [mk "path/L1.OLB"] $st`）

- 成功返回 `DboLib`（object type **5**）；`$lib GetName $out` = 大写全路径。
- `$lib NewPackagesIter $st` → `DboLibPackagesIter`，packages=0；`$lib NewSymbolsIter $st` → `DboLibSymbolsIter`，symbols=0。
- `$sess MarkAllLibForSave $lib`（`[self,lib]`）→ DboState；`$sess SaveLib $lib` → `DboState OK=1`；磁盘写出 **5120 B 的 L1.OLB** + `L1.OLBlck` 16384 B。
- 意义：headless 可从零建空库（之后再往库里加 package/symbol，SaveLib 落盘）。

### 3.1 往新建库加 package 并验证持久化（2026-12-24，成功！）

```tcl
set lib [$sess CreateLib [mk "C:/.../L2.OLB"] $st]
set pkg [$lib NewPackage [mk "PKG1"] $st]   ;# -> DboPackage (type 31)，GetName=PKG1
$sess MarkAllLibForSave $lib
$sess SaveLib $lib                          ;# OK=1 -> L2.OLB 5632 B + L2.OLBlck
$sess RemoveLib $lib                        ;# OK=1
set lib2 [$sess GetLib [mk "C:/.../L2.OLB"] $st]
$lib2 NewPackagesIter $st -> NextPackage    ;# 重新打开后有 1 个 package: PKG1
```

**库的保存-重开回读是正常的**（对比设计 `SaveDesign` 重开回读看不到改动的坑）：新建库 → NewPackage → SaveLib → RemoveLib → GetLib 能读回 PKG1。

### 3.2 新建库里 NewCell / NewPart / NewPackage 的落盘情况（2026-12-24）

在新建 L3.OLB 上直接调（都成功返回对象，`$st Code=0`）：

| 调用 | 返回 | GetName $out |
| --- | --- | --- |
| `$lib NewCell [mk "CELL1"] $st` | `DboCell*`（type **6**） | `CELL1` |
| `$lib NewPart [mk "PART1"] $st` | `DboLibPart*`（type **24**） | `PART1` |
| `$lib NewPackage [mk "PKG1"] $st` | `DboPackage*`（type **31**） | `PKG1` |

`MarkAllLibForSave` + `SaveLib` → OK=1；**重开 L3.OLB 后** `NewCellsIter→NextCell`=0、`NewPartsIter→NextPart`=0、`NewPackagesIter→NextPackage`=1。

→ 裸 `NewCell` / `NewPart` 的对象 SaveLib 后**不会出现在重开库里**（package 会）；可能要用 `DboLib_SaveCell` / `DboLib_SavePart` 或把它们挂进 package（未进一步验证）。

## 4. `DboWire_NewJunction` 验证（之前"未验证 OK"→ 已验证）

```tcl
set s [$w NewJunction $cp]   ;# DboState: OK=1 Failed=0 Code=0 Severity=0 Message=""
```

- 同会话效果：`$page GetWireAtJunction $cp $st` 由 `NULL` 变成 `DboWire*`（type 20），证明 junction 真加上了；
- 页面 `GetWireCount $st`=158、wire `GetPointCount $st`=2、该点 `GetConnectionCount $cp $st`=2 都没变（junction 不算 wire）；
- `SaveDesign` OK=1 后重开，`GetWireAtJunction $cp $st` 又是 `NULL`（与前面"SaveDesign 重开回读看不到改动"一致，持久化未确认）。

## 5. `DboWire` 其余 getter（PS15 首条 wire，type 20）

| 调用 | 结果 |
| --- | --- |
| `$w GetPointCount $st` | 2 |
| `$w GetStartPoint $st` / `GetEndPoint $st` | `CPoint*` |
| `$w GetStart $st` / `GetEnd $st` | `DboConnection*`（裸指针，Tcl 不可用） |
| `$w GetLineStyle $st` / `GetLineWidth $st` / `GetColor $st` | 5 / 3 / 48 |
| `$w GetBoundingBox`（零参或带 `$st` 都可） | `CRect*` |
| `$w GetNetAliasArray` / `GetDispPropArray` | `DboPtrArray`（裸指针读不了；alias 走 `NewAliasesIter $st`） |
| `$w GetCreatedByDB $st` / `GetDisplayPropsPermitted $st` | 0 / 1 |
| `$w GetPointPosition $cp $st` | 0（该点就是顶点 0） |
| `$w AreConnectionsAbuttingAtPoint $cp $st` | 0 |
| `$w GetConnection 0 $st` | `DboConnection*` |

## 6. `DboWire` 谓词 + 样式 setter（2026-12-24，PS15 首条 wire：竖线）

**只读谓词**：

| 调用 | 结果 |
| --- | --- |
| `$w IsHorizontal $st` / `IsVertical $st` / `IsNonOrthogonal $st` / `IsZeroLen $st` / `IsGlobal $st` | 0 / **1** / 0 / 0 / 0 |
| `$w IsBundleObject`（零参） | 0 |
| `$w IsBoundingBoxDirty`（零参） | 1 |
| `$w PointOnWire $cp`（端点） | 0 |
| `$w JunctionOnWire $cp`（端点） | -1 |
| `$w PointIsJunction $cp $st` | 0 |
| `$w NewJunctionsIter $st` | `DboWireJunctionsIter` |

**样式 setter（在副本 var15m 上试，before = style 5 / width 3 / color 48）**：

```tcl
$w SetLineStyle 0      ;# -> DboState
$w SetLineWidth 10     ;# -> DboState
$w SetColor 2          ;# -> DboState
# 同会话回读: style=0 width=10 color=2 （生效）
# $sess SaveDesign $d -> OK=1
# 重开后的同一个 wire: style=5 width=3 color=48 （又回到旧值 —— 与 SaveDesign 重开回读失效一致）
```

→ 线型/线宽/颜色的 setter 在**会话内**确实生效；能否在 GUI 正常保存未验证。

