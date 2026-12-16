# net-pin-index.tcl — headless：每个展平网络 → 全部引脚（含层级路径与 canonical DB 路径）
#
#   tclsh net-pin-index.tcl <dbo-dll> <design.dsn> <out.json>
#
# 做法：
#   $design IsFlatDesign $st  <- 必须！否则 NewFlatNetsIter 为空
#   NewFlatNetsIter $st -> NextFlatNet $st -> GetName
#   $flatNet NewPortOccurrencesIter $st -> NextPortOccurrence $st
#       GetPinName / GetPinNumber / GetRefPathName / GetCanonicalName 1（小写 canonical，与 DboDBQuery 的路径一致）
# 输出 JSON：
#   {"design": "...", "netCount": N, "pinCount": M,
#    "nets": {"DGND": [{"ref":"X1","name":"20","num":"20","path":"X1/20","canon":"@x.top(sch_1):ins1103781:\\20\\"}, ...]}}
#   ref 取自 path 的倒数第二段（X1/20 -> X1；FPGA_PWM1/U50/PGND1 -> U50）。
# 只读：不 MarkModified、不 Save。

if {$argc < 3} { puts stderr "usage: tclsh net-pin-index.tcl <dbo-dll> <dsn> <out.json>"; exit 2 }
set dll [lindex $argv 0]
set dsn [lindex $argv 1]
set out [lindex $argv 2]

if {[catch {load $dll DboTclWriteBasic} e]} { puts stderr "LOADFAIL: $e"; exit 3 }
if {![file isfile $dsn]} { puts stderr "missing design: $dsn"; exit 2 }

proc mkc {v} { return [DboTclHelper_sMakeCString $v 0] }
proc js {s} {
    set o ""
    foreach ch [split $s ""] {
        switch -- $ch {
            "\"" { append o "\\\"" } "\\" { append o "\\\\" }
            "\n" { append o "\\n" } "\r" { append o "\\r" } "\t" { append o "\\t" }
            default { append o $ch }
        }
    }
    return "\"$o\""
}
proc rd {p} { if {$p eq "NULL" || $p eq ""} { return "" } ; return [DboTclHelper_sGetConstCharPtr $p] }

set sess [DboTclHelper_sCreateSession]
set st   [DboState]
set d [$sess GetDesign [mkc $dsn] $st]
if {$d eq "NULL" || [$st Failed]} { puts stderr "cannot open design: $dsn"; exit 4 }
set dname [rd [set np [mkc $dsn]]]
set dname [string range $dsn [expr {[string last "/" $dsn]+1}] end]

# 点亮 flat net
catch {$d IsFlatDesign $st}

set fit [$d NewFlatNetsIter $st]
set netPairs {}
set nNet 0
set nPin 0
set fh [open $out w]
fconfigure $fh -encoding utf-8 -translation lf
puts -nonewline $fh "\{\"design\":[js $dsn],\"nets\":\{"

set firstNet 1
while {1} {
    set fn ""; if {[catch {set fn [$fit NextFlatNet $st]}]} break
    if {$fn eq "NULL"} break
    incr nNet
    set nmc [mkc ""]; catch {$fn GetName $nmc}; set nm [rd $nmc]
    catch {DboTclHelper_sDeleteCString $nmc}

    set pins {}
    set pi ""; set c [catch {set pi [$fn NewPortOccurrencesIter $st]} e]
    if {$c == 0 && $pi ne "NULL"} {
        while {1} {
            set po ""; if {[catch {set po [$pi NextPortOccurrence $st]}]} break
            if {$po eq "NULL"} break
            incr nPin
            set pnc [mkc ""]; catch {$po GetPinName $pnc}; set pname [rd $pnc]; catch {DboTclHelper_sDeleteCString $pnc}
            set nnc [mkc ""]; catch {$po GetPinNumber $nnc}; set pnum [rd $nnc]; catch {DboTclHelper_sDeleteCString $nnc}
            set rpc [mkc ""]; catch {$po GetRefPathName $rpc}; set rpath [rd $rpc]; catch {DboTclHelper_sDeleteCString $rpc}
            set canon ""
            catch {set cp [$po GetCanonicalName 1]; set canon [rd $cp]; catch {DboTclHelper_sDeleteCString $cp}}
            # ref = path 的倒数第二段（X1/20 -> X1；FPGA_PWM1/U50/PGND1 -> U50）
            set segs [split $rpath "/"]; set ref ""
            if {[llength $segs] >= 2} { set ref [lindex $segs end-1] }
            lappend pins "\{\"ref\":[js $ref],\"name\":[js $pname],\"num\":[js $pnum],\"path\":[js $rpath],\"canon\":[js $canon]\}"
        }
        catch {delete_DboFlatNetPortOccurrencesIter $pi}
    }
    if {!$firstNet} { puts -nonewline $fh "," }
    set firstNet 0
    puts -nonewline $fh "[js $nm]:\[[join $pins ,]\]"
    puts "  net=$nm pins=[llength $pins]"
}
catch {delete_DboDesignFlatNetsIter $fit}
puts -nonewline $fh "\},\"netCount\":$nNet,\"pinCount\":$nPin\}\n"
close $fh
puts "ok nets=$nNet pins=$nPin -> $out"
exit 0
