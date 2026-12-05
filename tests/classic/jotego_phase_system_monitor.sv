// SPDX-License-Identifier: GPL-3.0-or-later
// Passive monitor for the isolated JTFRAME full-system experiment.
module jotego_phase_system_monitor (
    input clk, reset_n, reference_reset, expect_fast,
    input as_n, uds_n, lds_n, rnw,
    input [23:1] addr,
    input [2:0] fc,
    input fast_select, ramready,
    input nominal_phi1, nominal_phi2, phi1, phi2,
    input dtack_n, chip_dtack_n, artificial, fallback,
    input [10:0] debt,
    input recovered
);
    integer tick=0, last_phase_tick=-10;
    integer recoveries=0, max_debt=0, fallback_clocks=0;
    integer fallback_reads=0, fallback_writes=0, fast_fetches=0;
    integer tas_reads=0, tas_writes=0, chip_phases=0;
    integer reset_reference_mismatches=0;
    reg expect_phi1=0, old_as=1, old_ds=1, old_fallback=0;
    reg sampled_phi1=0, sampled_nominal_phi1=0;
    wire ds_n=uds_n && lds_n;
    wire [23:0] byte_addr={addr,1'b0};
    always @(posedge clk) begin
        sampled_phi1=phi1;
        sampled_nominal_phi1=nominal_phi1;
        tick=tick+1;
        if(!reset_n) begin
            expect_phi1=0;
            old_as=1;old_ds=1;old_fallback=0;
            last_phase_tick=tick-10;
        end else begin
            if(phi1 && phi2)$fatal(1,"JTFRAME full-system simultaneous phases");
            if((phi1 && !expect_phi1) || (phi2 && expect_phi1))
                $fatal(1,"JTFRAME full-system phase alternation");
            if(phi1 || phi2) begin
                if(!artificial && tick-last_phase_tick<2)
                    $fatal(1,"JTFRAME full-system nominal phase spacing");
                expect_phi1=phi2;
                last_phase_tick=tick;
            end
            if(debt>max_debt)max_debt=debt;
            if(debt>=1024)$fatal(1,"JTFRAME full-system recovery debt exceeded conservative bound");
            if(recovered)recoveries=recoveries+1;
            if(!as_n && !fast_select) begin
                // The public reset immediately resets amiga_clk; the inherited
                // CPU reset arrives later through reset_d/syscontrol. Those
                // aborted cycles have no running nominal phase reference.
                // Keep alternation/spacing/DTACK checks active; suspend only
                // the comparison with that resetting external reference.
                if({phi1,phi2}!={nominal_phi1,nominal_phi2}) begin
                    if(!reference_reset)
                        $fatal(1,"JTFRAME full-system chip cycle phase mismatch at %06x",byte_addr);
                    else reset_reference_mismatches=reset_reference_mismatches+1;
                end
                if(dtack_n!=chip_dtack_n)$fatal(1,"JTFRAME full-system replaced chip DTACK");
                if(phi1 || phi2)chip_phases=chip_phases+1;
            end
            if(fallback) begin
                fallback_clocks=fallback_clocks+1;
                if(!as_n && fast_select && !ramready && !dtack_n)
                    $fatal(1,"JTFRAME full-system fallback acknowledged busy DDR/cache");
                if(!old_fallback) begin
                    if(rnw)fallback_reads=fallback_reads+1;
                    else fallback_writes=fallback_writes+1;
                end
            end
            if(!as_n && old_as && fast_select && fc[1])fast_fetches=fast_fetches+1;
            if(!as_n && !ds_n && old_ds && byte_addr==24'h201100) begin
                if(rnw)tas_reads=tas_reads+1;
                else tas_writes=tas_writes+1;
            end
            old_as=as_n;old_ds=ds_n;old_fallback=fallback;
        end
    end
    always @(negedge as_n) if(reset_n && !reference_reset && !fast_select) begin
        if(!sampled_phi1 || !sampled_nominal_phi1)
            $fatal(1,"JTFRAME full-system chip cycle began off nominal Phi1");
    end
    final begin
        if(chip_phases==0)$fatal(1,"JTFRAME full-system chip-phase coverage missing");
        // Profile selection is runtime HPS state, so one compiled simulator
        // retains the monitor when reused for A500, Plus and A600 ROMs.
        if(expect_fast && (fast_fetches==0 || tas_reads<2 || tas_writes<2))
            $fatal(1,"JTFRAME full-system coverage missing fetch=%0d TAS read/write=%0d/%0d",fast_fetches,tas_reads,tas_writes);
`ifdef JTFRAME_EXPECT_FALLBACK
        if(expect_fast && (fallback_reads==0 || fallback_writes==0))
            $fatal(1,"JTFRAME full-system long DDR did not exercise read and write fallback: %0d/%0d",fallback_reads,fallback_writes);
`else
        if(fallback_clocks!=0)$fatal(1,"JTFRAME full-system ordinary DDR unexpectedly used fallback");
`endif
        $display("PASS JTFRAME full-system monitor: FastRAM profile=%0d recovered=%0d maxdebt=%0d fallback clocks=%0d read/write cycles=%0d/%0d, FastRAM fetches=%0d TAS-address read/write strobes=%0d/%0d, chip phases=%0d, reset-reference transitions=%0d",expect_fast,recoveries,max_debt,fallback_clocks,fallback_reads,fallback_writes,fast_fetches,tas_reads,tas_writes,chip_phases,reset_reference_mismatches);
    end
endmodule

bind cpu_wrapper jotego_phase_system_monitor jtframe_system_monitor (
    .clk(clk),.reset_n(reset),
    .expect_fast(|classic_system_tb.emu.frontend.applied_status[9:8]),
    .reference_reset(classic_system_tb.emu.reset || classic_system_tb.emu.reset_d),.as_n(as_o),.uds_n(uds_o),.lds_n(lds_o),.rnw(wr_o),
    .addr(cpu_addr_o),.fc(fc_o),.fast_select(sel_z2ram),.ramready(ramready),
    .nominal_phi1(ph1),.nominal_phi2(ph2),.phi1(jt_phi1),.phi2(jt_phi2),
    .dtack_n(jt_dtack),.chip_dtack_n(chip_dtack),
    .artificial(phase_fence.artificial_active),.fallback(phase_fence.fallback_active),
    .debt(phase_fence.recovery.missing),.recovered(phase_fence.recovery.recover)
);
