#!/usr/bin/env python3
"""Generate simulation-only equivalents for legacy Quartus constructs."""
from pathlib import Path
import sys
root=Path(__file__).resolve().parents[2]
out=Path(sys.argv[1]);out.mkdir(parents=True,exist_ok=True)
(out/'build_id.v').write_text('`define BUILD_DATE "simulation"\n')
s=(root/'rtl/sdram_ctrl.v').read_text()
old='inout  reg [15:0] sd_data'
assert s.count(old)==1
s=s.replace(old,'inout      [15:0] sd_data')
old="sd_data <= p_oe ? p_data : 16'hZZZZ;"
assert s.count(old)==1
s=s.replace(old,'sim_pad_oe <= p_oe; sim_pad_data <= p_data;')
# Preserve both the data and the output-enable registers. Verilator cannot
# resolve a procedural Z assignment to an inout reg; continuous Z is supported.
i=s.index('\n);')+3
s=s[:i]+"\nreg sim_pad_oe;\nreg [15:0] sim_pad_data;\nassign sd_data = sim_pad_oe ? sim_pad_data : 16'hzzzz;\n"+s[i:]
(out/'sdram_ctrl_sim.v').write_text('// Generated for simulation; Quartus uses rtl/sdram_ctrl.v.\n'+s)
