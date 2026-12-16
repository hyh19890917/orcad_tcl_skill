# 编辑 API 探针：`DboWire_NewName` / `NewJunction` 与 `DboState` 错误诊断（实测）

headless（17.4 x64，PS15 副本）。这些是**写** API，只改副本；先说结论：**官方 Tcl 脚本里这些创建/命名 API 的调用数为 0**，自己探时主要靠 `DboState` 的错误码/消息。

## 1. `DboState` 错误诊断（通用，先掌握这个）

很多 `Dbo*_New*` / `Set*` 方法返回 `DboState`（而不是抛 Tcl 异常）；调用"没报错但也没生效"时，用它查原因：

```tcl
set s [$obj SomeMethod ...]          ;# DboState*
set ok  [$s OK]                      ;# 1 成功 / 0 失败
set bad [$s Failed]                  ;# 1 失败
set code [$s Code]                   ;# 整数错误码，如 1071
set sev  [$s Severity]               ;# 2 = Error（1 可能是 Warning）
set msg [DboTclHelper_sMakeCString ""]
$s Message $msg                      ;# 出参 CString：完整错误文本
set text [DboTclHelper_sGetConstCharPtr $msg]
```

实测失败样例：`OK=0`、`Failed=1`、`Code=1071`、`Severity=2`、`Message` =
`ERROR(ORDBDLL-1071): There must be a visible source for the net name.`

> 直接把失败当"接口没生效"会误判成 API 不存在；先读 `Code`/`Message` 再决定。

## 2. `DboWire_NewName`：给 wire 加网络名（alias）

签名（CSV）：`NewName self,name,location,font,rotation,color` → **self + 5 个参数**：

```tcl
set cp  [DboTclHelper_sMakeCPoint $x $y]                                  ;# CPoint*
set lf  [DboTclHelper_sMakeLOGFONT Arial 8 0 0 0 400 0 0 0 0 7 0 1 16]    ;# LOGFONT*（14 参）
set s   [$wire NewName [DboTclHelper_sMakeCString "TESTNET"] $cp $lf 0 0] ;# 返回 DboState*
```

- 参数表确认：`name=CString`、`location=CPoint*`、`font=LOGFONT*`、`rotation=int`、`color=int`；少给参数报 `Wrong number of arguments ... argument 6`（说明 5 个参数都要给）。
- **headless 实测结果**：调用不抛错，但返回 `DboState` 为 **失败**：`Code=1071`，message 固定为 `ERROR(ORDBDLL-1071): There must be a visible source for the net name.`
  - 试过原点/线中点两种 location，都是 1071；wire 的 `GetNetName` 不变（仍是 `N649924`），`NewAliasesIter` 仍是 **0**；
  - 触发条件未知：看起来需要"页面可见 / 有可见的命名源（net name source）"的上下文（或某个可见性状态），headless 下没满足；
  - **结论**：`DboWire_NewName` 的参数形态已确认，但 headless 无法用它命名网络；要写网络名得走 Capture 内（`PlaceNetAlias` 宿主命令是另一条已知路，见 [`host-place-api.md`](host-place-api.md)）。

## 3. `DboWire_NewJunction`

签名：`NewJunction self,location`（CPoint*）。实测 `[$wire NewJunction $cp]` 返回 `DboState*`（不抛异常；未逐项验证 `OK`，也未做保存回读）。配套迭代器：`$wire NewJunctionsIter $st` → `NextJunction`。

## 4. 其余创建 API 的 overload 探测（2026-12-17，全部未命中）

| 方法 | 尝试过的调用形态（`$page`/`$sch` 打头） | 结果 |
| --- | --- | --- |
| `DboPage_NewWireScalar` | `(page, CPoint*, CPoint*)`、`(page, CPoint*, CPoint*, DboState)`、`(page, int, int, int, int)`、`(page, int, int, int, int, DboState)`、`(page)`、`(page, CPoint*, CPoint*, int)` | 全部 `No matching function for overloaded 'DboPage_NewWireScalar'` |
| `DboSchematic_NewPage` | `(sch)`、`(sch, Tcl 字符串)`、`(sch, CString)`、`(sch, str, DboState)` | 全部 `No matching function for overloaded 'DboSchematic_NewPage'` |

结论：这些 C++ overload 在 Tcl 绑定里**没有可调用签名**（与 `DboTclUtils_GetComponentsAndCountInJSON` 同类）。结合官方 tcl 调用数均为 0，headless 下**不要**用这些 API 建线/建页；在 Capture 内用宿主放置命令（见 [`host-place-api.md`](host-place-api.md)）或 GUI。

## 5. 没探完 / 注意

- `DboPage_NewWireScalar` / `DboPage_NewWireBus` / `DboPage_NewNetScalar` / `DboPage_NewAlias` / `DboWire_NewAlias` / `DboPage_NewPlacedInst` 都是 **overloaded**，官方 tcl 调用数为 0；要调需先逐位探测签名（本轮未展开）。
- 任何写 API 都建议在**设计副本**上试，并 `SaveDesign` 后**重新打开**验证是否真的落盘（参见 [`property-and-session-api.md`](property-and-session-api.md) §3.2 的变体持久化反例）。
- 新建/修改后若走保存：`$sess SaveDesign $design` 返回 DboState；`[$s OK] == 1` 才算成功。
