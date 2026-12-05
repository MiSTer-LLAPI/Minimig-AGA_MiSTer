# Amiga Classic uses the platform clock constraints and the CPU's own SDC.
# No blanket cross-domain or "helps fitting" multicycle exceptions are added.
# Check the actual fitted paths before introducing any timing exception.
derive_pll_clocks
derive_clock_uncertainty

# First sampling stages only. Second stages remain fully timed.
set_false_path -to {*frontend*controllers*p1_meta[*]}
set_false_path -to {*frontend*controllers*p2_meta[*]}
set_false_path -to {*frontend*controllers*flags_meta[*]}
set_false_path -to {*frontend*controllers*osd_meta}
set_false_path -to {*frontend*controllers*mode_meta[*]}
set_false_path -to {*frontend*controllers*reset_meta}
set_false_path -to {*frontend*controllers*user50_meta[*]}
set_false_path -to {*frontend*controllers*vblank_meta}
set_false_path -to {*frontend*controllers*mode_flags_meta[*]}
set_false_path -to {*frontend*controllers*native_meta[*]}
