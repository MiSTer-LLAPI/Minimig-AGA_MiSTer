`timescale 1ns/1ps
module ide_host_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1;
    wire [2:0] request;
    wire [4:0] mgmt_address;
    wire mgmt_write, mgmt_read;
    wire [15:0] mgmt_writedata, mgmt_readdata;
    reg [3:0] io_address = 0;
    reg io_read = 0, io_write = 0;
    reg [31:0] io_writedata = 0;
    wire [31:0] io_readdata;
    wire irq, drq;
    wire [1:0] drive_en;
    wire [31:0] sd_lba [2];
    wire [1:0] sd_rd, sd_wr;
    reg [1:0] sd_ack = 0;
    reg [8:0] sd_buff_addr = 0;
    reg [7:0] sd_buff_dout = 0;
    reg sd_buff_wr = 0;
    wire [7:0] sd_buff_din [2];
    reg [1:0] img_mounted = 0;
    reg img_readonly = 0;
    reg [63:0] img_size = 0;
    wire [1:0] drive_present;
    wire busy;

    ide ata (
        .clk(clk), .rst_n(!reset), .irq(irq), .drq(drq), .use_fast(1'b1),
        .no_data(), .drive_en(drive_en), .io_address(io_address),
        .io_read(io_read), .io_readdata(io_readdata), .io_write(io_write),
        .io_writedata(io_writedata), .io_32(1'b0), .io_wait(), .request(request),
        .mgmt_address(mgmt_address[3:0]), .mgmt_write(mgmt_write),
        .mgmt_writedata(mgmt_writedata), .mgmt_read(mgmt_read), .mgmt_readdata(mgmt_readdata)
    );
    classic_ide_host #(.TIMEOUT_BITS(12)) host (
        .clk(clk), .reset(reset), .ide_request(request),
        .ide_address(mgmt_address), .ide_write(mgmt_write),
        .ide_writedata(mgmt_writedata), .ide_read(mgmt_read), .ide_readdata(mgmt_readdata),
        .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
        .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr),
        .sd_buff_din(sd_buff_din), .img_mounted(img_mounted),
        .img_readonly(img_readonly), .img_size(img_size), .drive_present(drive_present), .busy(busy)
    );

    reg [7:0] disk [0:1][0:8191];
    integer storage_reads = 0, storage_writes = 0;
    reg stall_transport = 0;
    integer disk_device, disk_byte, disk_base;
    reg disk_write;
    initial forever begin
        wait (|sd_rd || |sd_wr);
        disk_device = sd_rd[1] || sd_wr[1];
        disk_write = sd_wr[disk_device];
        disk_base = sd_lba[disk_device] * 512;
        if (sd_rd == 3 || sd_wr == 3 || (|sd_rd && |sd_wr)) $fatal(1, "overlapping storage requests");
        if (disk_base + 511 > 8191) $fatal(1, "out of range storage request");
        if (stall_transport) begin
            wait (!(|sd_rd) && !(|sd_wr));
        end else begin
            repeat (8) @(negedge clk);
            sd_ack[disk_device] = 1;
            if (disk_write) storage_writes = storage_writes + 1;
            else storage_reads = storage_reads + 1;
            for (disk_byte = 0; disk_byte < 512; disk_byte = disk_byte + 1) begin
                @(negedge clk);
                sd_buff_addr = disk_byte;
                if (disk_write) begin
                    @(posedge clk); #1;
                    disk[disk_device][disk_base + disk_byte] = sd_buff_din[disk_device];
                end else begin
                    sd_buff_dout = disk[disk_device][disk_base + disk_byte];
                    sd_buff_wr = 1;
                end
            end
            @(negedge clk);
            sd_buff_wr = 0;
            sd_ack = 0;
        end
        @(negedge clk);
    end

    task wr(input [3:0] a, input [15:0] v);
        begin
            @(negedge clk); io_address = a; io_writedata = v; io_write = 1;
            @(negedge clk); io_write = 0;
            repeat (2) @(negedge clk);
        end
    endtask
    task rd(input [3:0] a, output [15:0] v);
        begin
            @(negedge clk); io_address = a; io_read = 1;
            @(negedge clk); v = io_readdata[15:0]; io_read = 0;
            repeat (2) @(negedge clk);
        end
    endtask
    reg [15:0] status;
    task wait_status(input [7:0] mask, input [7:0] expected);
        integer polls;
        begin : wait_loop
            for (polls = 0; polls < 20000; polls = polls + 1) begin
                rd(14, status);
                if ((status[7:0] & mask) == expected) disable wait_loop;
            end
            $fatal(1, "status timeout got=%04x mask=%02x expected=%02x hoststate=%0d req=%b", status, mask, expected, host.state, request);
        end
    endtask
    task mount_now(input [1:0] devices, input [63:0] bytes, input bit protect);
        begin
            @(negedge clk); img_size = bytes; img_readonly = protect; img_mounted = devices;
            @(negedge clk); img_mounted = 0;
        end
    endtask
    task mount(input integer device_id, input [31:0] sectors, input bit protect);
        begin
            mount_now(1 << device_id, {32'd0,sectors} << 9, protect);
            repeat (32) @(negedge clk);
        end
    endtask
    task command_lba(input bit dev, input [27:0] lba, input [7:0] cnt, input [7:0] cmd);
        begin
            wr(6, {8'd0, 3'b111, dev, lba[27:24]});
            wr(2, cnt); wr(3, lba[7:0]); wr(4, lba[15:8]); wr(5, lba[23:16]); wr(7, cmd);
        end
    endtask
    reg [15:0] value;
    integer j, k;
    task read_sector(input integer dev, input integer lba);
        reg [15:0] expected;
        integer w;
        begin
            wait_status(8'h89, 8'h08);
            for (w = 0; w < 256; w = w + 1) begin
                rd(0, value);
                expected = {disk[dev][lba*512+w*2+1], disk[dev][lba*512+w*2]};
                if (value !== expected) $fatal(1, "read mismatch dev=%0d lba=%0d word=%0d got=%04x expected=%04x", dev, lba, w, value, expected);
            end
        end
    endtask
    task expect_error(input [7:0] expected);
        begin
            wait_status(8'h89, 8'h01);
            rd(1, value);
            if (value[7:0] != expected) $fatal(1, "ATA error %04x expected %02x", value, expected);
        end
    endtask
    reg [15:0] identify [0:255];
    task collect_identify(input [31:0] expected_sectors);
        reg [31:0] expected_cylinders;
        integer word_number;
        begin
            expected_cylinders = expected_sectors / 1008;
            if (expected_cylinders > 65535) expected_cylinders = 65535;
            if (!expected_cylinders && expected_sectors) expected_cylinders = 1;
            wait_status(8'h89, 8'h08);
            for (word_number = 0; word_number < 256; word_number = word_number + 1)
                rd(0, identify[word_number]);
            if (identify[1] !== expected_cylinders[15:0] ||
                {identify[61],identify[60]} !== expected_sectors)
                $fatal(1,"IDENTIFY geometry/capacity got=%0d/%0d expected=%0d/%0d",
                       identify[1],{identify[61],identify[60]},expected_cylinders,expected_sectors);
            wait_status(8'h89, 0);
        end
    endtask
    task identify_capacity(input bit dev, input [31:0] expected_sectors);
        begin
            command_lba(dev, 0, 1, 8'hec);
            collect_identify(expected_sectors);
        end
    endtask
    integer before_reads, before_writes;
    initial begin
        for (j = 0; j < 2; j = j + 1)
            for (k = 0; k < 8192; k = k + 1) disk[j][k] = (k ^ (k >> 8) ^ (j * 8'h9d));
        // Mount metadata during reset must be retained.
        mount(0, 16, 0);
        mount(1, 8, 1);
        reset = 0;
        wait_status(8'hc9, 8'h40);
        if (drive_en != 3) $fatal(1, "both drives not enabled");

        command_lba(0, 0, 1, 8'hec);
        wait_status(8'h89, 8'h08);
        for (j = 0; j < 256; j = j + 1) rd(0, identify[j]);
        if (identify[0] != 'h0040 || identify[1] != 1 || identify[47] != 'h8001 || identify[49] != 'h0200 || identify[60] != 16 || identify[61] != 0)
            $fatal(1, "IDENTIFY mismatch %04x/%04x/%04x/%04x/%04x", identify[0], identify[47], identify[49], identify[60], identify[61]);
        if (identify[48] || identify[63] || identify[83]) $fatal(1, "unsupported feature advertised");
        wait_status(8'h89, 0);

        command_lba(0, 2, 2, 8'h20);
        read_sector(0, 2); read_sector(0, 3);
        wait_status(8'h89, 0);
        rd(2, value); if (value[7:0]) $fatal(1, "read count not exhausted");
        rd(3, value); if (value[7:0] != 3) $fatal(1, "read final address wrong");

        command_lba(0, 4, 2, 8'h30);
        for (j = 0; j < 2; j = j + 1) begin
            wait_status(8'h89, 8'h08);
            for (k = 0; k < 256; k = k + 1) wr(0, 16'ha500 ^ (j*256+k));
        end
        wait_status(8'h89, 0);
        if (storage_writes != 2 || !irq) $fatal(1, "write completion/IRQ missing");
        for (j = 0; j < 512; j = j + 1)
            if ({disk[0][2048+j*2+1], disk[0][2048+j*2]} !== (16'ha500 ^ j)) $fatal(1, "write image byte order mismatch word %0d", j);
        command_lba(0, 4, 2, 8'h20); read_sector(0, 4); read_sector(0, 5);
        wait_status(8'h89, 0);

        // Slave data is independent and write protection rejects data phase.
        command_lba(1, 1, 1, 8'h20); read_sector(1, 1); wait_status(8'h89, 0);
        before_writes = storage_writes;
        command_lba(1, 1, 1, 8'h30); expect_error(8'h04);
        if (storage_writes != before_writes) $fatal(1, "readonly image written");

        // One-sector MULTIPLE blocks are supported and accurately advertised.
        command_lba(0, 0, 1, 8'hc6); wait_status(8'h89, 0);
        command_lba(0, 6, 2, 8'hc4); read_sector(0, 6); read_sector(0, 7); wait_status(8'h89, 0);
        command_lba(0, 0, 16, 8'hc6); expect_error(8'h04);

        // CHS translation, including sector-to-head carry after INIT PARAMS.
        wr(6, 8'ha3); wr(2, 4); wr(7, 8'h91); wait_status(8'h89, 0);
        wr(6, 8'ha0); wr(2, 2); wr(3, 4); wr(4, 0); wr(5, 0); wr(7, 8'h20);
        read_sector(0, 3); read_sector(0, 4); wait_status(8'h89, 0);

        // Count zero means 256 sectors, not an empty successful command.
        before_reads = storage_reads;
        command_lba(0, 15, 2, 8'h20); expect_error(8'h10);
        command_lba(0, 0, 0, 8'h20); expect_error(8'h10);
        command_lba(0, 0, 1, 8'hff); expect_error(8'h04);
        if (storage_reads != before_reads) $fatal(1, "invalid command reached storage");
        command_lba(0, 0, 1, 8'he7); wait_status(8'h89, 0);

        // Software reset while a data phase is outstanding must recover.
        command_lba(0, 0, 1, 8'h20); wait_status(8'h89, 8'h08);
        wr(14, 4); repeat (64) @(negedge clk); wr(14, 0);
        wait_status(8'hc9, 8'h40);
        rd(2, value); if (value[7:0] != 1) $fatal(1, "SRST count signature");
        command_lba(0, 1, 1, 8'h20); read_sector(0, 1); wait_status(8'h89, 0);

        // Missing transport completion reports a bounded error.
        stall_transport = 1;
        command_lba(0, 1, 1, 8'h20); expect_error(8'h40);
        stall_transport = 0;

        // Geometry is derived outside the IDENTIFY mux, but guest-visible
        // words retain the original exact floor/minimum/saturation semantics.
        before_reads = storage_reads; before_writes = storage_writes;
        mount(0, 1007, 0); identify_capacity(0, 1007);
        mount(0, 1008, 0); identify_capacity(0, 1008);
        mount(0, 2015, 0); identify_capacity(0, 2015);
        mount(0, 2016, 0); identify_capacity(0, 2016);
        mount(0, 66059279, 0); identify_capacity(0, 66059279);
        mount(0, 66059280, 0); identify_capacity(0, 66059280);
        mount(0, 66060288, 0); identify_capacity(0, 66060288);
        mount(0, 32'h10000000, 0); identify_capacity(0, 32'h10000000);
        mount_now(1, 64'hffffffffffffffff, 0); identify_capacity(0, 32'h10000000);

        // Overlapping mount calculations do not overwrite the other bank.
        mount_now(1, 64'd2016 * 512, 0);
        mount_now(2, 64'd3024 * 512, 0);
        identify_capacity(0, 2016); identify_capacity(1, 3024);
        mount_now(3, 64'd100800 * 512, 0);
        identify_capacity(0, 100800); identify_capacity(1, 100800);

        // Replace metadata after word 0 is prepared, immediately before the
        // host reaches word 1. The pending geometry must stall publication,
        // not expose the cached result for the preceding capacity.
        command_lba(0, 0, 1, 8'hec);
        wait (mgmt_write && mgmt_address == 15);
        if (mgmt_writedata !== 16'h0040) $fatal(1,"missed IDENTIFY word zero");
        mount_now(1, 64'd7056 * 512, 0);
        collect_identify(7056);

        // A platform reset during calculation preserves mounted metadata and
        // its completion; the subsequent ATA command needs no second mount.
        mount_now(1, 64'd8064 * 512, 0);
        repeat (4) @(negedge clk);
        reset = 1; repeat (8) @(negedge clk); reset = 0;
        wait_status(8'hc9, 8'h40);
        identify_capacity(0, 8064); identify_capacity(1, 100800);
        if (storage_reads != before_reads || storage_writes != before_writes)
            $fatal(1,"IDENTIFY geometry requested image blocks");
        mount(1, 0, 1);
        command_lba(1, 0, 1, 8'hec); expect_error(8'h04);
        if (drive_en != 1) $fatal(1, "unmounted slave still present");

        $display("PASS IDE: actual ide.v, exact mount-time IDENTIFY geometry, LBA/CHS, multi-sector read/write, master/slave, readonly, ranges, MULTIPLE, flush, SRST and timeout (%0d reads/%0d writes)", storage_reads, storage_writes);
        $finish;
    end
    initial begin
        repeat (1000000) @(negedge clk);
        $fatal(1, "global test timeout state=%0d req=%b", host.state, request);
    end
endmodule
