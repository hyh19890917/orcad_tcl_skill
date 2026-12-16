# net-page-index.tcl — headless：导出并修复「wire → 展平网络」JSON，供网络→页索引使用
#
#   tclsh net-page-index.tcl <dbo-dll> <design.dsn> <out-fixed.json>
#
# 做法：调用 DboTclUtils_GetDesignFlatNetNameInJSON $design（返回裸 Tcl 字符串），
#       它输出的 JSON 带 trailing comma（,} / ,]）不能直接 parse；
#       这里用 regsub 去掉 ] 或 } 前的逗号，写成合法 JSON。
#       结构: Design.Occ.<occ>.Pages.<page>.Wire[{ID,SchNetName,FlatNetName}]
#
# 下一步接索引：
#   node <skill>/scripts/flatnet-index.mjs <out-fixed.json> <index.json>
#
# 只读：不 MarkModified、不 Save；.dsn 可能被 Capture 独占，建议在副本上跑。

if {$argc < 3} { puts stderr "usage: tclsh net-page-index.tcl <dbo-dll> <dsn> <out-fixed.json>"; exit 2 }
set dll [lindex $argv 0]
set dsn [lindex $argv 1]
set out [lindex $argv 2]

if {[catch {load $dll DboTclWriteBasic} e]} { puts stderr "LOADFAIL: $e"; exit 3 }
if {![file isfile $dsn]} { puts stderr "missing design: $dsn"; exit 2 }

proc mkc {v} { return [DboTclHelper_sMakeCString $v 0] }

set sess [DboTclHelper_sCreateSession]
set st   [DboState]
set pc   [mkc $dsn]
set design [$sess GetDesign $pc $st]
if {$design eq "NULL" || [$st Failed]} { puts stderr "cannot open design: $dsn"; exit 4 }

set raw ""
if {[catch {set raw [DboTclUtils_GetDesignFlatNetNameInJSON $design]} e]} {
    puts stderr "GetDesignFlatNetNameInJSON failed: $e"; exit 5
}

set pat {,(\s*[\]\x7d])}
set badCount [regexp -all $pat $raw]
regsub -all $pat $raw {\1} fixed

set fh [open $out w]
fconfigure $fh -encoding utf-8 -translation lf
puts -nonewline $fh $fixed
close $fh

# 粗统计：页（"Wire" 数组数）、wire 数（每条 wire 有 ID/SchNetName/FlatNetName）
set pageCount [llength [regexp -all -inline {"Wire":\[} $fixed]]
set wireCount [llength [regexp -all -inline {"SchNetName":} $fixed]]
puts "raw=[string length $raw] chars, trailingCommas=$badCount"
puts "pages(wire arrays)=$pageCount, wires=$wireCount"
puts "ok -> $out"

catch {$sess RemoveDesign $design}
catch {DboTclHelper_sDeleteCString $pc}
catch {$st -delete}
catch {DboTclHelper_sDeleteSession $sess}
exit 0
