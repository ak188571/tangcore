`timescale 1ns/1ps
module tb_equivalence;
    reg clk=0, pclk=0, resetn=0, overlay=0, window_toggle=0;
    always #23.264 clk=~clk;
    always #6.734 pclk=~pclk;
    reg [31:0] config_word=0, widths=32'h03050709;
    wire [31:0] applied, old_applied;
    reg [8:0] dot=0, line=0;
    reg [1:0] phase=0;
    reg [5:0] field=0;
    always @(posedge clk) begin
        phase<=phase+1'b1;
        if(phase==0)begin
            dot<=dot==340 ? 0 : dot+1'b1;
            if(dot==340)begin
                line<=line==261 ? 0 : line+1'b1;
                if(line==261)field<=field+1'b1;
            end
        end
    end
    // Alternate all 64 palette entries with thin bright strokes. Change the
    // source each native field so Bloom and RGB afterglow see moving edges.
    wire [5:0] color=(dot[4:0]==field[4:0]) ? 6'd48 :
                     (dot[5:0]+line[5:0]) ^ field ^ {line[2:0],dot[7:5]};
    `define FEATURES .CRT_REV(5),.BEAM_SPOT(1),.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)
    `define INPUTS .clk(clk),.resetn(resetn),.color(color),.cycle(dot),.scanline(line),.sample(16'h1234),.aspect_8x7(1'b0),.core_config(config_word),.overscan_widths(widths),.overlay(overlay),.osd_window(32'h01011010),.osd_window_toggle(window_toggle),.overlay_color(15'h4a53),.clk_pixel(pclk),.clk_5x_pixel(pclk)
    nes2hdmi #(`FEATURES) dut(`INPUTS,.crt_config_applied(applied));
    prior_video #(`FEATURES) reference(`INPUTS,.crt_config_applied(old_applied));
    `undef INPUTS
    `undef FEATURES

    integer clocks=0, visible=0, osd=0, transitions=0, cases_run=0;
    reg [3:0] classes=0;
    reg [63:0] colors=0;
    reg [31:0] last_active=0;
    always @(negedge pclk)begin
        if({dut.cx,dut.cy,dut.rgb,dut.crt_config_active,applied} !==
           {reference.cx,reference.cy,reference.rgb,reference.crt_config_active,old_applied})
            $fatal(1,"HDMI mismatch at %0d,%0d cfg=%h new=%h old=%h",dut.cx,dut.cy,dut.crt_config_active,dut.rgb,reference.rgb);
        if(dut.crt.beam_class !== reference.crt.beam_class)
            $fatal(1,"beam class mismatch at %0d,%0d",dut.cx,dut.cy);
        if(dut.mem_portB_addr !== reference.mem_portB_addr)
            $fatal(1,"framebuffer address mismatch at %0d,%0d",dut.cx,dut.cy);
        clocks++;
        if(dut.crt_config_active!=last_active)transitions++;
        last_active=dut.crt_config_active;
        if(dut.cx>=160 && dut.cx<1120 && dut.cy<720)begin
            visible++;
            if(dut.osd_pixel)osd++;
            if(resetn && dut.scan_enabled && dut.crt_config_active[21] && dut.scan_depth!=0)
                classes[dut.crt.beam_class]=1;
        end
    end
    always @(posedge clk)if(dut.mem_portA_we)colors[dut.mem_portA_wdata]=1;
    task automatic show(input reg [31:0] mode);
        config_word=mode;
        // Allow a frame-boundary mailbox transfer, then compare a full frame.
        do @(negedge pclk); while(dut.cx!=0 || dut.cy!=2 || applied!==mode);
        repeat(1650*750)@(negedge pclk);
        cases_run++;
    endtask
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        show(0);
        for(int scan=0;scan<4;scan++)for(int blur=0;blur<4;blur++)
            show(32'h00210000 | (scan<<19) | (blur<<17));
        show(32'h00190000);                     // scan, fixed beam depth
        show(32'h803b1000);                     // NTSC, scan, blur
        show(32'h803b1080);                     // RF
        show(32'h00fb2600 | 32'h168);           // mask, spot, focus and convergence
        show(32'h00390c10);                     // Bloom and RGB persistence
        overlay=1;window_toggle=1;
        show(32'hffbffff8);                     // curve, tone, overscan and OSD
        @(negedge clk);resetn=0;
        repeat(16)@(negedge clk);resetn=1;
        show(32'h00210000);show(0);
        if(classes!==4'hf || colors!==64'hffffffffffffffff || !osd || transitions<20)
            $fatal(1,"insufficient test coverage");
        $display("PASS NES equivalence cases=%0d clocks=%0d aperture=%0d osd=%0d transitions=%0d classes=%b palette=%h",cases_run,clocks,visible,osd,transitions,classes,colors);
        $finish;
    end
    initial begin repeat(85*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule
