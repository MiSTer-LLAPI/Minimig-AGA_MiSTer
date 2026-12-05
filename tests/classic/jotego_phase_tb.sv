// SPDX-License-Identifier: GPL-3.0-or-later
`timescale 1ns/1ps
// Real FX68K/JTFRAME wrapper, Amiga clocks and chip bridge; dedicated synthetic
// FastRAM model injects implementation latency. No CPU/bridge state is forced.
module jotego_phase_tb;
    reg clk=0;
    always #5 clk=~clk;
    reg rst=1,reset_n=0;
    initial begin repeat(8) @(negedge clk);rst=0;repeat(512) @(negedge clk);reset_n=1;end
    wire c1,c3,clk7_en,clk7n_en,cck;
    wire [9:0] eclk;
    amiga_clk amiga_clock(.clk_28(clk),.reset_n(!rst),.c1(c1),.c3(c3),
        .clk7_en(clk7_en),.clk7n_en(clk7n_en),.cck(cck),.eclk(eclk));
    // These are the phases sampled by the reference FX68K in this clock domain.
    wire nominal_phi1=!c1 && c3, nominal_phi2=c1 && !c3;
    wire phi1,phi2,dtack_n,aligning,artificial,fallback;
    wire [23:1] address;
    wire [23:0] byte_address={address,1'b0};
    wire [15:0] cpu_read_data,cpu_write_data;
    wire as_n,uds_n,lds_n,rnw,reset_out_n;
    wire [2:0] fc;
    reg [2:0] ipl_n=3'b111;
    wire fast_select=byte_address>=24'h200000 && byte_address<24'h202000;
    wire fast_transfer=!as_n && fast_select && !(uds_n && lds_n);
    reg fast_busy=1;
    wire chip_dtack_n;
    classic_jtframe_phase_fence phase_fence(
        .clk(clk),.rst(!reset_n),.nominal_phi1(nominal_phi1),.nominal_phi2(nominal_phi2),
        .ASn(as_n),.DSn({uds_n,lds_n}),.RnW(rnw),.fast_select(fast_select),
        .fast_busy(fast_busy),.chip_dtack_n(chip_dtack_n),.phi1(phi1),.phi2(phi2),
        .dtack_n(dtack_n),.realigning(aligning),.artificial_active(artificial),.fallback_active(fallback));
    jtframe_m68k cpu(
        .clk(clk),.rst(!reset_n),.cpu_cen(phi1),.cpu_cenb(phi2),
        .BERRn(1'b1),.VPAn(~&fc),.BGACKn(1'b1),.HALTn(1'b1),.RESETn(reset_out_n),
        .eab(address),.ASn(as_n),.LDSn(lds_n),.UDSn(uds_n),.eRWn(rnw),
        .DTACKn(dtack_n),.iEdb(cpu_read_data),.oEdb(cpu_write_data),
        .BRn(1'b1),.BGn(),.IPLn(ipl_n),.FC(fc));

    reg [15:0] memory[0:4095],fast_memory[0:4095];
    reg [15:0] fast_read_data=0;
    wire [15:0] chip_read_data,chip_write_data;
    wire [23:1] chip_address;
    wire chip_rd,chip_hwr,chip_lwr;
    wire [15:0] device_data={chip_address,1'b0}<24'h002000 ? memory[chip_address[12:1]] : 16'hffff;
    wire peripheral_wait=byte_address==24'h001006;
    reg [6:0] dma_phase=0;
    always @(posedge clk) dma_phase<=dma_phase+1'b1;
    wire dma_request=dma_phase[6:4]==3'd1;
    minimig_m68k_bridge bridge(.clk(clk),.clk7_en(clk7_en),.clk7n_en(clk7n_en),
        .c1(c1),.c3(c3),.eclk(eclk),.cck(cck),.vpa(peripheral_wait),
        .dbr(dma_request),.dbs(1'b1),.xbs(1'b0),.nrdy(1'b0),.bls(),.blit_nasty(1'b0),
        .memory_config(4'd0),._as(as_n || fast_select),._lds(lds_n),._uds(uds_n),
        .r_w(rnw),.cpu_long(1'b0),.long_en(),._dtack(chip_dtack_n),
        .rd(chip_rd),.hwr(chip_hwr),.lwr(chip_lwr),.address(address),.address_out(chip_address),
        .data(chip_read_data),.cpudatain(cpu_write_data),.data_out(chip_write_data),
        .data_in(device_data),.rd_cyc(),._cpu_reset(reset_n),.cpu_halt(1'b0),
        .host_cs(1'b0),.host_adr(23'd0),.host_we(1'b0),.host_bs(2'b00),.host_wdat(16'd0),
        .host_rdat(),.host_ack());
    assign cpu_read_data=fast_select && !as_n ? fast_read_data : chip_read_data;
    always @(posedge clk) begin
        if(reset_n && chip_hwr) memory[chip_address[12:1]][15:8]<=chip_write_data[15:8];
        if(reset_n && chip_lwr) memory[chip_address[12:1]][7:0]<=chip_write_data[7:0];
    end

    // Each DS-delimited transaction has its own request/response, including
    // both halves of TAS while AS stays low. DTACK never precedes data ready.
    reg pending=0;
    integer delay_left=0,fast_count=0,fast_reads=0,fast_writes=0;
    integer extra_delay=0,long_mode=0;
    reg long_read_seen=0,long_write_seen=0;
    initial if(!$value$plusargs("LONG=%d",long_mode))long_mode=0;
    initial if(!$value$plusargs("DELAY=%d",extra_delay)) extra_delay=0;
    always @(posedge clk) begin
        if(!reset_n || !fast_transfer) begin pending<=0;fast_busy<=1;end
        else if(!pending) begin
            pending<=1;fast_busy<=1;fast_count<=fast_count+1;
            case(fast_count%8)
                0:delay_left<=0+extra_delay;1:delay_left<=1+extra_delay;
                2:delay_left<=2+extra_delay;3:delay_left<=3+extra_delay;
                4:delay_left<=7+extra_delay;5:delay_left<=15+extra_delay;
                6:delay_left<=31+extra_delay;default:delay_left<=64+extra_delay;
            endcase
            // Hold each TAS half beyond the old counter capacity. The first
            // half triggers fallback; it must persist through the DS gap.
            if(long_mode && byte_address==24'h201002)begin
                if(rnw && !long_read_seen)begin
                    delay_left<=5000;long_read_seen<=1;
                end else if(!rnw && long_read_seen && !long_write_seen)begin
                    delay_left<=5000;long_write_seen<=1;
                end
            end
        end else if(delay_left!=0) delay_left<=delay_left-1;
        else if(fast_busy) begin
            fast_busy<=0;
            if(rnw)begin fast_read_data<=fast_memory[address[12:1]];fast_reads<=fast_reads+1;end
            else begin
                if(!uds_n)fast_memory[address[12:1]][15:8]<=cpu_write_data[15:8];
                if(!lds_n)fast_memory[address[12:1]][7:0]<=cpu_write_data[7:0];
                fast_writes<=fast_writes+1;
            end
        end
    end

    integer p,i,k,fast_code=0;
    task emit(input[15:0] value);begin memory[p]=value;p=p+1;end endtask
    initial begin
        for(i=0;i<4096;i=i+1)begin memory[i]=16'h4e71;fast_memory[i]=0;end
        if(!$value$plusargs("FAST_CODE=%d",fast_code))fast_code=0;
        memory[0]=0;memory[1]='h2000;memory[2]=fast_code ? 'h0020 : 0;memory[3]='h0100;
        memory['h34]=0;memory['h35]='h1800;
        for(i='h800;i<='h805;i=i+1)memory[i]=0;
        p='h80;
        for(k=0;k<16;k=k+1)begin
            // Fast data accesses are interleaved with real chip-bus ROM fetches.
            emit('h33fc);emit(16'ha55a+k);emit('h0020);emit('h1000);
            emit('h13fc);emit('h005a);emit('h0020);emit('h1003);
            emit('h13fc);emit(16'h00a0+k);emit('h0020);emit('h1002);
            emit('h4af9);emit('h0020);emit('h1003);
            emit('h3039);emit('h0020);emit('h1002);
            // Every iteration checks fresh data; a mismatch executes ILLEGAL.
            emit('h0c40);emit(16'ha0da+(k<<8));emit('h6702);emit('h4afc);
            emit('h33c0);emit('h0000);emit('h1004);
            emit('h3239);emit('h0020);emit('h1000);
            emit('h0c41);emit(16'ha55a+k);emit('h6702);emit('h4afc);
            emit('h33c1);emit('h0000);emit('h1000);
            emit('h33c0);emit('h0000);emit('h1002);
        end
        emit('h4e70);
        emit('h33fc);emit('h1234);emit('h0000);emit('h1008);
        emit('h46fc);emit('h2000);emit('h4e72);emit('h2000);
        emit('h33fc);emit('hc0de);emit('h0000);emit('h100a);emit('h60fe);
        p='hc00;
        emit('h33fc);emit('hbeef);emit('h0000);emit('h1006);emit('h4e73);
        // Distinct chip and FastRAM arrays: code can fetch from either.
        for(i=0;i<4096;i=i+1)fast_memory[i]=memory[i];
    end

    integer legitimate_phases=0,peripheral_waits=0,dma_waits=0;
    integer recoveries=0,boundaries=0,odd_debt_boundaries=0;
    integer software_resets=0,iacks=0,fallback_cycles=0;
    integer maximum_debt=0;
    reg iack_seen=0;
    reg sampled_phi1=0,sampled_nominal_phi1=0;
    reg [3:0] boundary_phases=0;
    integer tick=0,last_phase_tick=-10;
    always @(posedge clk)begin
        sampled_phi1=phi1;sampled_nominal_phi1=nominal_phi1;
        tick=tick+1;
        if(phi1 || phi2)begin
            if(!artificial && tick-last_phase_tick<2)
                $fatal(1,"nominal phase resumed before minimum half-cycle spacing");
            last_phase_tick=tick;
        end
        if(reset_n)begin
            if(phase_fence.recovery.missing>maximum_debt)maximum_debt=phase_fence.recovery.missing;
            if(phase_fence.recovery.missing>=1024)$fatal(1,"recovery debt escaped the conservative bound");
            if(fallback)begin
                fallback_cycles=fallback_cycles+1;
                if(!as_n && fast_select && fast_busy && !dtack_n)
                    $fatal(1,"fallback acknowledged an unfinished backend transaction");
            end
            if(!as_n && !fast_select)begin
                if({phi1,phi2}!=={nominal_phi1,nominal_phi2})
                    $fatal(1,"legitimate chip/peripheral wait changed nominal phases at %06x",byte_address);
                if(dtack_n!==chip_dtack_n)$fatal(1,"chip DTACK was replaced");
                if(phi1 || phi2)legitimate_phases=legitimate_phases+1;
                if(peripheral_wait && dtack_n)peripheral_waits=peripheral_waits+1;
                if(dma_request && dtack_n)dma_waits=dma_waits+1;
            end
            if(phase_fence.recovery.recover)recoveries=recoveries+1;
            if(phase_fence.state==1 && as_n)begin
                boundaries=boundaries+1;boundary_phases[{c1,c3}]=1;
                if(phase_fence.recovery.missing[0])odd_debt_boundaries=odd_debt_boundaries+1;
            end
            if(!as_n && &fc)begin
                if(!iack_seen)iacks=iacks+1;
                iack_seen=1;
            end else iack_seen=0;
        end
    end
    always @(negedge as_n)if(reset_n && !fast_select)begin
        if(!sampled_phi1 || !sampled_nominal_phi1)
            $fatal(1,"chip access began on an accelerated/misaligned phase");
    end
    always @(negedge reset_out_n)if(reset_n)software_resets=software_resets+1;
    initial begin
        wait(reset_n);wait(memory['h804]=='h1234);
        repeat(4096)@(negedge clk);ipl_n=3'b101;
        wait(memory['h803]=='hbeef);ipl_n=3'b111;
        wait(memory['h805]=='hc0de);
        if(memory['h800]!==16'ha569 || memory['h801]!==16'hafda || memory['h802]!==16'hafda)
            $fatal(1,"CPU FastRAM/chip readback mismatch %04x/%04x/%04x",memory['h800],memory['h801],memory['h802]);
        if(software_resets!=1 || iacks!=1)$fatal(1,"RESET/IRQ sequence failed");
        if(fast_reads<48 || fast_writes<64 || recoveries==0 || odd_debt_boundaries==0)
            $fatal(1,"artificial recovery cases absent: reads%0d writes%0d recovery%0d odd%0d",fast_reads,fast_writes,recoveries,odd_debt_boundaries);
        if(long_mode && (!long_read_seen || !long_write_seen || fallback_cycles==0))
            $fatal(1,"long TAS stalls and watchdog fallback were not exercised");
        if(!long_mode && fallback_cycles!=0)$fatal(1,"normal fixture unexpectedly entered fallback");
        if(boundary_phases!=4'b1111)$fatal(1,"all four chipset boundary phases were not exercised");
        if(peripheral_waits==0 || dma_waits==0 || legitimate_phases==0)
            $fatal(1,"legitimate wait cases absent");
        $display("PASS JTFRAME phase fence: FastCode=%0d delayOffset=%0d, real FX68K/bridge, %0d FastRAM reads/%0d writes, %0d recovery phases, %0d boundaries (%0d odd debt, phase mask %b), DMA/ECLK and RESET/IRQ/RTE; fallback clocks%0d maxdebt%0d",fast_code,extra_delay,fast_reads,fast_writes,recoveries,boundaries,odd_debt_boundaries,boundary_phases,fallback_cycles,maximum_debt);
        $finish;
    end
    initial begin repeat(500000)@(negedge clk);$fatal(1,"JTFRAME fence timeout addr=%06x AS=%b DTACK=%b words=%04x/%04x/%04x",byte_address,as_n,dtack_n,memory['h800],memory['h804],memory['h805]);end
endmodule
