#!/usr/bin/env python3
"""Expand the fixed Classic QIP manifest for simulation, with vendor models.

This is not a general Tcl interpreter: it collects both known CPU branches,
then filters them by the requested variant below. Missing HDL is an error.
"""
from pathlib import Path
import re
ROOT=Path(__file__).resolve().parents[2]
def collect(path,seen=None):
    seen=seen if seen is not None else set()
    result=[]
    for line in path.read_text().splitlines():
        if line.lstrip().startswith("#"):continue
        match=re.search(r'-name (\w+) (?:\[file join \$::quartus\(qip_path\) )?"?([^"\]\s]+)',line)
        if not match: continue
        kind,name=match.groups()
        p=((path.parent if 'qip_path' in line else ROOT)/name).resolve()
        if p in seen:continue
        seen.add(p)
        if kind=='QIP_FILE':result+=collect(p,seen)
        elif kind in ('VERILOG_FILE','SYSTEMVERILOG_FILE'):
            if not p.is_file():raise FileNotFoundError(f'{path}: missing HDL source {p}')
            result.append(p)
    return result
if __name__=='__main__':
    import sys
    cpu=sys.argv[1] if len(sys.argv)>1 else 'fx68k'
    assert cpu in ('fx68k','nuked','jtframe')
    sources=collect(ROOT/'classic.qip')
    if cpu!='nuked':sources=[p for p in sources if '/nuked/' not in str(p) and p.name!='nuked_adapter.sv']
    else:sources=[p for p in sources if '/fx68k/' not in str(p)]
    if cpu!='jtframe':sources=[p for p in sources if '/jotego/' not in str(p)]
    sources += [ROOT/'sys'/p for p in ('hps_io.sv','video_mixer.sv','scandoubler.v','hq2x.sv','gamma_corr.sv','video_freak.sv','math.sv','iir_filter.v')]
    sources += [ROOT/'rtl/sim/system/sim_lib'/p for p in ('altsyncram.v','pll_sim.sv')]
    sources.append(ROOT/'tests/classic/sim_lib/dpram.sv')
    if len(sys.argv)>2:
        simdir=Path(sys.argv[2]).resolve()
        sources=[simdir/'sdram_ctrl_sim.v' if p.name=='sdram_ctrl.v' else p for p in sources]
    for p in dict.fromkeys(sources):print(p)
