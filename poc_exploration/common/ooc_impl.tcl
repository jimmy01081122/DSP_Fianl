# Shared Out-Of-Context (OOC) Synthesis + Implementation Tcl script for xc7z020clg400-1
# Expected environment or Tcl variables passed via -tclargs:
#   top_module clock_period_ns max_dsp sv_file1 [sv_file2 ...]
# If max_dsp >= 0, passes -max_dsp $max_dsp to synth_design (e.g. 0 for fabric-only).

if { $argc < 4 } {
    puts "ERROR: Usage: ooc_impl.tcl <top_module> <clock_period_ns> <max_dsp> <sv_file1> ..."
    exit 1
}

set top_module      [lindex $argv 0]
set clock_period_ns [lindex $argv 1]
set max_dsp         [lindex $argv 2]
set sv_files        [lrange $argv 3 end]
set part            "xc7z020clg400-1"

puts "=== OOC_IMPL: top=$top_module part=$part period=${clock_period_ns}ns max_dsp=$max_dsp ==="

foreach f $sv_files {
    read_verilog -sv $f
}

# Pre-synthesis clock constraint (used by synth_design for timing-driven optimization)
set xdc_file "ooc_constraints.xdc"
set fp [open $xdc_file w]
puts $fp "create_clock -name clk -period $clock_period_ns \[get_ports clk\]"
puts $fp "set_input_delay -clock clk 0.5 \[remove_from_collection \[all_inputs\] \[get_ports clk\]\]"
puts $fp "set_output_delay -clock clk 0.5 \[all_outputs\]"
close $fp
read_xdc $xdc_file

if { $max_dsp >= 0 } {
    synth_design -top $top_module -part $part -mode out_of_context -max_dsp $max_dsp
} else {
    synth_design -top $top_module -part $part -mode out_of_context
}

file mkdir reports
report_utilization -file "reports/post_synth_util.rpt"
report_timing_summary -delay_type min_max -report_unconstrained -max_paths 5 -file "reports/post_synth_timing.rpt"

opt_design
place_design
route_design

report_utilization -file "reports/post_route_util.rpt"
report_timing_summary -delay_type min_max -report_unconstrained -max_paths 5 -file "reports/post_route_timing.rpt"

# Extract concise machine-readable timing metrics
set setup_paths [get_timing_paths -max_paths 1 -nworst 1 -setup]
if { [llength $setup_paths] > 0 } {
    set wns [get_property SLACK $setup_paths]
} else {
    set wns "NA"
}
set hold_paths [get_timing_paths -max_paths 1 -nworst 1 -hold]
if { [llength $hold_paths] > 0 } {
    set whs [get_property SLACK $hold_paths]
} else {
    set whs "NA"
}

set sf [open "reports/summary_metrics.txt" w]
puts $sf "TOP=$top_module"
puts $sf "PART=$part"
puts $sf "TOOL_VERSION=[version -short]"
puts $sf "CLOCK_PERIOD_NS=$clock_period_ns"
puts $sf "MAX_DSP=$max_dsp"
puts $sf "POST_ROUTE_WNS_NS=$wns"
puts $sf "POST_ROUTE_WHS_NS=$whs"
close $sf

puts "=== OOC_IMPL_DONE: top=$top_module WNS=$wns WHS=$whs ==="
exit 0
