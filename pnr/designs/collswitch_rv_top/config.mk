export PLATFORM          = asap7
export DESIGN_NAME       = collswitch_rv_top
export VERILOG_FILES     = /workspace/rtl/vc_fifo.v \
                           /workspace/rtl/input_port_vc.v \
                           /workspace/rtl/mpre_dawfa.v \
                           /workspace/rtl/cgt_regs.v \
                           /workspace/rtl/rv32i_fmc.v \
                           /workspace/rtl/st_oat.v \
                           /workspace/rtl/switch_crossbar.v \
                           /workspace/rtl/collswitch_rv_top.v
export SDC_FILE          = /workspace/pnr/designs/collswitch_rv_top/constraint.sdc

export CORE_UTILIZATION  = 45
export CORE_ASPECT_RATIO = 1
export CORE_MARGIN       = 2
export PLACE_DENSITY_LB_ADDON = 0.15
export GPL_PLACE_IOS     = 1
export SKIP_LAST_GASP    = 1
export SYNTH_HIERARCHICAL = 1
export RTLMP_FLOW        = 0
