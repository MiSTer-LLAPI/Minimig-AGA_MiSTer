// SPDX-License-Identifier: GPL-3.0-or-later
// Experimental boundary policy for the unmodified JTFRAME phase generator.
// Included only by the guarded JTFRAME target. See README.md here.
module classic_jtframe_phase_fence #(parameter integer MAX_FAST_CLOCKS=1024) (
    input  wire clk,
    input  wire rst,
    input  wire nominal_phi1,
    input  wire nominal_phi2,
    input  wire ASn,
    input  wire [1:0] DSn,
    input  wire RnW,
    input  wire fast_select,
    input  wire fast_busy,
    input  wire chip_dtack_n,
    output reg  phi1,
    output reg  phi2,
    output wire dtack_n,
    output wire realigning,
    output wire artificial_active,
    output wire fallback_active
);
    localparam NORMAL=0, FAST=1, ALIGN=2, FALLBACK=3;
    reg [1:0] state=ALIGN;
    reg expect_phi1=0;
    // Two clk_sys periods per nominal CPU half-cycle. Recovery inside Fast
    // RAM may be faster; crossing back to the fixed phase waits at least two.
    reg [1:0] gap=3;
    wire fast_cycle = !ASn && fast_select;
    wire jt_phi1,jt_phi2,jt_dtack_n;
    // Stop accumulating recovery debt before the finite vendor counter can
    // wrap. At most one charge per two system clocks is possible with 1/4.
    // The supported limit (<=2048 clocks) is safely below 2048 phase charges.
    reg [10:0] fast_clocks=0;
    reg backend_strobe_seen=0;
    wire budget_expired=fast_clocks==MAX_FAST_CLOCKS-1;
    wire jt_reset = rst || ASn || !fast_select || state==ALIGN || state==FALLBACK;
    wire backend_dtack_n=ASn || &DSn || !backend_strobe_seen || fast_busy;

    // Only physical implementation latency on the dedicated FastRAM backend
    // belongs here. All device/DMA/CIA accesses retain the original bridge.
    // The existing Classic integration has no external 68000 bus owner.
    jtframe_68kdtack_cen #(.MFREQ(28375)) recovery (
        .rst(jt_reset),.clk(clk),.cpu_cen(jt_phi1),.cpu_cenb(jt_phi2),
        .bus_cs(fast_cycle && !(&DSn)),.bus_busy(fast_busy),
        .bus_legit(1'b0),.bus_ack(1'b0),.BGACKn(1'b1),
        .RnW(RnW),.ASn(ASn),.DSn(DSn),.num(4'd1),.den(5'd4),
        .waitn(2'd0),.DTACKn(jt_dtack_n),.fave(),.fworst()
    );
    assign dtack_n = fast_cycle ? (state==FALLBACK ? backend_dtack_n : jt_dtack_n) : chip_dtack_n;
    assign artificial_active = state==FAST && fast_cycle;
    assign fallback_active = state==FALLBACK;
    assign realigning = state==ALIGN || (state==FAST && ASn);

    always @* begin
        phi1=0;phi2=0;
        if(!rst) begin
            if(state==FAST && fast_cycle) begin
                phi1=jt_phi1;phi2=jt_phi2;
            end else if((state==NORMAL && !fast_cycle) || (state==ALIGN && ASn) || state==FALLBACK) begin
                if(gap!=0) begin
                    phi1=nominal_phi1 && expect_phi1;
                    phi2=nominal_phi2 && !expect_phi1;
                end
            end
        end
    end
    always @(posedge clk) begin
        if(rst) begin
            state<=ALIGN;expect_phi1<=0;gap<=3;fast_clocks<=0;backend_strobe_seen<=0;
        end else begin
            backend_strobe_seen<=fast_cycle && !(&DSn);
            if(state!=FAST || ASn)fast_clocks<=0;
            else if(!budget_expired)fast_clocks<=fast_clocks+1'b1;
            if(phi1 || phi2) begin
                expect_phi1<=phi2;
                gap<=0;
            end else if(gap!=3) gap<=gap+1'b1;
            case(state)
                NORMAL: if(fast_cycle) state<=FAST;
                // Masking with ASn above stops the next phase immediately,
                // before this state register sees the end of the transfer.
                FAST: if(ASn) state<=ALIGN;
                      else if(budget_expired)state<=FALLBACK;
                // The next expected nominal phase resumes the held CPU even
                // with AS low. DTACK remains asserted only by the backend;
                // the CPU can execute arbitrarily many ordinary wait states.
                FALLBACK: if(ASn)state<=NORMAL;
                ALIGN: if(ASn && (phi1 || phi2)) state<=NORMAL;
                default: state<=ALIGN;
            endcase
        end
    end
`ifdef SIMULATION
    initial if(MAX_FAST_CLOCKS<8 || MAX_FAST_CLOCKS>2048)
        $fatal(1,"Classic JTFRAME MAX_FAST_CLOCKS must be in 8..2048");
    always @(posedge clk) if(!rst) begin
        if(nominal_phi1 && nominal_phi2)
            $fatal(1,"Classic phase reference asserts both phases");
        if((phi1 && !expect_phi1) || (phi2 && expect_phi1))
            $fatal(1,"Classic JTFRAME fence lost CPU phase alternation");
        if(state==FAST && !ASn && !fast_select)
            $fatal(1,"FastRAM classification changed within a bus cycle");
    end
`endif
endmodule
