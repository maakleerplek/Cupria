set out [open /audit/reference-results.txt w]
proc check {name body} {
    global out
    if {[catch {uplevel 1 $body} result]} {puts $out "FAIL $name: $result"} else {puts $out "PASS $name: $result"}
    flush $out
}
check import {open_gerber /audit/test-board.gbr -outname copper}
check isolation {isolate copper -dia 0.2 -passes 2 -overlap 30 -combine True -outname isolation}
check svg_export {export_svg isolation /audit/reference-isolation.svg}
check cnc_generation {cncjob isolation -dia 0.2 -z_cut -0.08 -z_move 2 -feedrate 180 -feedrate_z 60 -spindlespeed 12000 -outname cnc}
check gcode_export {write_gcode cnc /audit/reference.nc}
check save_project {save_project /audit/reference.FlatPrj}
check new_geometry {new_geometry geometry}
check rectangle {add_rectangle geometry 0 0 10 10}
check circle {add_circle geometry 5 5 2}
check geometry_export {export_svg geometry /audit/reference-geometry.svg}
close $out
quit_app
