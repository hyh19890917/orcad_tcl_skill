# 几何点 / 区域查询 API 实测（17.4 headless，PS15）

按坐标点/矩形反查对象的三组迭代器，签名（CSV）都带显式参数表：

| 调用 | CSV 签名 | 实测结果（PS15） |
| --- | --- | --- |
| `$page NewWiresAtPointIter $CPoint $st` | `[self,pt,status]` | 正常；返回 `DboWiresAtPointIter`；在 wire 端点 `(1010,570)` 找到 **1 条 wire**（net `N649924`） |
| `$page NewWiresInAreaIter $CRect $st` | `[self,area,status]` | 正常；返回 `DboWiresInAreaIter`；矩形 `(0,0,3000,3000)` 内返回多条（前 3 条 net：`5V`、`0.75VTT`、`GND_IN`） |
| `$page NewObjectsAtPointIter $CPoint $st` | `[self,location,status]` | 正常；返回 `DboPageObjectsAtPointIter`；该点返回 **2 个对象**：类型 20、16 |
| `$page NewConnectivityObjectsAtPointIter $CPoint $st` | `[self,location,status]` | 正常；返回 `DboConnectivityObjectsAtPointIter`；同样 2 个对象（20、16） |

迭代器消费与释放：

```tcl
set it [$page NewWiresAtPointIter $cp $st]
for {set w [$it NextWire $st]} {$w ne "NULL"} {set w [$it NextWire $st]} { ... }
delete_DboWiresAtPointIter $it

set it2 [$page NewWiresInAreaIter $rect $st]
for {set w [$it2 NextWire $st]} {$w ne "NULL"} {set w [$it2 NextWire $st]} { ... }
delete_DboWiresInAreaIter $it2

set it3 [$page NewObjectsAtPointIter $cp $st]
for {set o [$it3 NextObject $st]} {$o ne "NULL"} {set o [$it3 NextObject $st]} { ... }
delete_DboPageObjectsAtPointIter $it3
# 对应：delete_DboConnectivityObjectsAtPointIter / delete_DboWiresAtPointIter
```

构造点/矩形：

```tcl
set cp   [DboTclHelper_sMakeCPoint 1010 570]
set rect [DboTclHelper_sMakeCRect 0 0 3000 3000]   ;# 4 个参数（left top right bottom）
```

对象类型号（`$o GetObjectType` 返回值）对照（`constants-17.4.txt`）：

| 类型号 | 名称 |
| --- | --- |
| 16 | `PORT_INSTANCE_SCALAR` |
| 20 | `WIRE_SCALAR` |
| 37 | `DBGLOBAL` |
| 38 | `OFF_PAGE_CONNECTOR` |
| 53 | `NET_BUS` |
| 67 | `NET_OCCURRENCE` |
| 73 | `SCHEMATIC_NET_BUS` |
| 74 | `FLAT_NET` |

**用途**：按坐标拾取（点选/框选）、点击点附近找 wire/引脚（上面 20+16 就是 wire + 引脚）、区域框选批量处理。**注意**：`NewObjectsAtPointIter` 返回的是页上的图形对象，不是网表；要连通件用 `NewWiresAtPointIter` / net 侧的迭代器。

实测命令均在 PS15 副本/原件的只读会话上运行（没改盘、没调 Save）。
