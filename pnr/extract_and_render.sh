#!/usr/bin/env bash
set -euo pipefail

DESIGN="${1:?Usage: extract_and_render.sh <design_name>}"
WORK_DIR="/workspace/pnr/work/${DESIGN}"
RESULTS="${WORK_DIR}/results/asap7/${DESIGN}/base"
REPORTS="${WORK_DIR}/reports/asap7/${DESIGN}/base"
LOGS="${WORK_DIR}/logs/asap7/${DESIGN}/base"

source /OpenROAD-flow-scripts/env.sh

cat > "${WORK_DIR}/extract_ppa.tcl" <<EOF
foreach lib [glob /OpenROAD-flow-scripts/flow/platforms/asap7/lib/NLDM/*_RVT_FF_*.lib*] {
    read_liberty \$lib
}
read_db ${RESULTS}/6_final.odb
read_sdc ${RESULTS}/6_final.sdc
if {[file exists ${RESULTS}/6_final.spef]} {
    read_spef ${RESULTS}/6_final.spef
}
puts "=== POST-ROUTE TIMING SUMMARY ==="
report_wns
report_tns
report_worst_slack -max
report_worst_slack -min
puts "=== POST-ROUTE POWER ==="
report_power
puts "=== POST-ROUTE DESIGN AREA ==="
report_design_area
puts "=== POST-ROUTE MODULE BREAKDOWN ==="
set block [ord::get_db_block]
set insts [\$block getInsts]
set dbu [\$block getDbUnitsPerMicron]
set die [\$block getDieArea]
puts [format "DIE_AREA_UM2 %.3f (%.2f x %.2f um)" \
    [expr {double([\$die dx]) * double([\$die dy]) / (\$dbu * \$dbu)}] \
    [expr {double([\$die dx]) / \$dbu}] \
    [expr {double([\$die dy]) / \$dbu}]]
array set mod_area {}
array set mod_cnt {}
foreach inst \$insts {
    set m [\$inst getMaster]
    set mtype [\$m getType]
    set mname [\$m getName]
    if {[string match "*FILL*" \$mname] || [string match "*TAP*" \$mname] || [string match "*DECAP*" \$mname]} {
        continue
    }
    if {\$mtype eq "CORE" || \$mtype eq "CORE_FEEDTHRU"} {
        set name [\$inst getName]
        set bbox [\$inst getBBox]
        set area [expr {double([\$bbox getDX]) * double([\$bbox getDY]) / (\$dbu * \$dbu)}]
        if {[string match "*u_rv32i_fmc*" \$name]} {
            set grp "RV32I_FMC"
        } elseif {[string match "*u_st_oat*u_mpre*" \$name] || [string match "*u_st_oat*u_norm*" \$name] || [string match "*u_st_oat*u_init*" \$name]} {
            set grp "MPRE_DAWFA"
        } elseif {[string match "*u_st_oat*" \$name]} {
            set grp "ST_OAT"
        } elseif {[string match "*u_cgt_regs*" \$name]} {
            set grp "CGT_Regs"
        } elseif {[string match "*gen_in_ports*" \$name]} {
            set grp "Input_VCs"
        } elseif {[string match "*u_crossbar*" \$name]} {
            set grp "Crossbar"
        } elseif {[string match "*gen_pp_fp32*" \$name] || [string match "*u_t01*" \$name] || [string match "*u_t23*" \$name] || [string match "*u_tall*" \$name]} {
            set grp "PerPort_FP32"
        } else {
            set grp "Clock_Buf_Misc"
        }
        if {![info exists mod_area(\$grp)]} {
            set mod_area(\$grp) 0.0
            set mod_cnt(\$grp) 0
        }
        set mod_area(\$grp) [expr {\$mod_area(\$grp) + \$area}]
        incr mod_cnt(\$grp)
    }
}
foreach grp [lsort [array names mod_area]] {
    puts [format "MOD_BREAKDOWN %s cells=%d area_um2=%.3f" \$grp \$mod_cnt(\$grp) \$mod_area(\$grp)]
}
exit
EOF

openroad -no_init -exit "${WORK_DIR}/extract_ppa.tcl" | tee "${REPORTS}/post_route_ppa_breakdown.rpt"

# Render high-res layout PNGs via offscreen OpenROAD GUI
cat > "${WORK_DIR}/render_layout.tcl" <<EOF
read_db ${RESULTS}/6_final.odb
gui::set_display_controls "Layers/*" visible true
gui::set_display_controls "Nets/*" visible true
gui::set_display_controls "Nets/Power" visible false
gui::set_display_controls "Nets/Ground" visible false
gui::set_display_controls "Instances/*" visible true
gui::fit
save_image -width 1600 ${WORK_DIR}/${DESIGN}_routed_layout.png

gui::set_display_controls "Nets/Signal" visible false
gui::set_display_controls "Nets/Clock" visible true
gui::fit
save_image -width 1600 ${WORK_DIR}/${DESIGN}_cts_placement.png
exit
EOF

QT_QPA_PLATFORM=offscreen openroad -gui -no_init "${WORK_DIR}/render_layout.tcl"
ls -lh "${WORK_DIR}"/*.png
echo "=== WIRE LENGTH & DRC SUMMARY ==="
grep -iE "wire length|total wirelength|number of violations|complete" "${LOGS}/5_2_route.log" | tail -n 15 || true
