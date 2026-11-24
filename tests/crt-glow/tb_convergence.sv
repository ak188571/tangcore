`timescale 1ns/1ps
module tb_convergence;
    reg clk=0, pclk=0, resetn=0;
`ifdef SNES
    always #23.273 clk=~clk;   // 21.484 MHz SNES master clock
    always #6.734 pclk=~pclk;  // 74.25 MHz HDMI pixel clock
`else
    always #23 clk=~clk;
    always #5 pclk=~pclk;
`endif
    reg [31:0] requested=32'h00010000;
    localparam CONV_BIT=32'h2000;
    localparam CURVE_BIT=32'h4000;
    localparam RGB=32'h00010000, COMPOSITE=32'h80030000;
    wire [31:0] widths=32'h03050709;
    wire [31:0] applied, old_applied;
    reg osd_toggle=0;
    reg extras=0;
    bit initial_flat=1;
    integer writer_epoch=0;
    function automatic bit grid(input integer x,y);
        return x%32==0 || y%28==0;
    endfunction
    function automatic [5:0] nes_code(input integer x,y);
        return grid(x,y) ? 6'd48 : 6'd13;
    endfunction
    function automatic [14:0] snes_code(input integer x,y,epoch);
        return grid(x,y) ? 15'h7fff : extras ? {5'(x/8),5'(y+epoch*7),5'(y/7)} : 15'h0000;
    endfunction
`ifdef SNES
    reg [1:0] phase=0;
    reg [8:0] dot=0,raster_y=0;
    // PPU.Y_OUT contains OUT_Y, which stops increasing in vertical blanking.
    // Supplying the raster counter here would falsely request line 1 at line 257.
    wire [8:0] ys = raster_y<224 ? raster_y : 9'd224;
    wire dotclk=phase[1];
    wire [8:0] xs={dot[7:0],dotclk};
    wire hblank=dot>=256;
    wire refresh=dot>=133 && dot<143;
    always @(posedge clk) if(!dut.pause_snes_for_frame_sync)begin
        phase<=phase+1'b1;
        if(phase==3)begin
            if(dot==340)begin
                dot<=0;
                if(raster_y==261)begin raster_y<=0;writer_epoch++;end else raster_y<=raster_y+1'b1;
            end else dot<=dot+1'b1;
        end
    end
    wire [14:0] color=snes_code(xs/2,ys,writer_epoch);
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.dotclk(dotclk),.hblank(hblank),.vblank(ys>=224),.rgb5(color),.xs(xs),.ys(ys),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.audio_l(16'h1234),.audio_r(16'h5678),.audio_ready(dotclk),.snes_refresh(refresh),.clk_pixel(pclk),.clk_5x_pixel(pclk),.locked(1'b1),.load_status(extras ? 5'd7 : 5'd0)
    snes2hdmi #(.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) reference(`PORTS(requested & ~CONV_BIT),.overscan_widths(widths),.crt_config_applied(old_applied));
    always @(negedge clk)if(initial_flat && resetn && dut.pause_snes_for_frame_sync!==reference.pause_snes_for_frame_sync)
        $fatal(1,"flat-mode SNES pause timing changed");
`else
    reg [8:0] cycle=0,scanline=0;
    always @(posedge clk) begin
        if(cycle==340) begin
            cycle<=0;
            scanline<=scanline==261?0:scanline+1'b1;
        end else cycle<=cycle+1'b1;
    end
    wire [5:0] color=nes_code(cycle,scanline-8);
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.color(color),.cycle(cycle),.scanline(scanline),.sample(16'h1234),.aspect_8x7(1'b0),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.clk_pixel(pclk),.clk_5x_pixel(pclk)
    nes2hdmi #(.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) reference(`PORTS(requested & ~CONV_BIT),.overscan_widths(widths),.crt_config_applied(old_applied));
`endif

    `undef PORTS
    reg [10:0] x,y;
`ifdef SNES
    iosys_bl616 #(.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1),.SUPPORT_CRT(1),.SUPPORT_ROMXFR(1)) capabilities();
`else
    iosys_bl616 #(.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1)) capabilities();
`endif
    initial if(capabilities.CONF_STR[127:0]!=";CRTCUR1;CRTCON1")$fatal(1,"missing core capability");
    reg covered;
    always @(posedge pclk)begin
        x<=dut.cx;y<=dut.cy;
`ifdef SNES
        covered<=dut.osd_pixel || dut.load_pixel;
`else
        covered<=dut.osd_pixel;
`endif
    end

    reg [23:0] game_ref, game_dut;
    reg rim;
    always @(posedge pclk)begin
        game_ref<=reference.game_rgb_display;
        game_dut<=dut.game_rgb_display;
        rim<=reference.curve_enabled && reference.curve_rim;
    end
    reg [23:0] games[960], measured_games[960], reference_rgb[960], measured_rgb[960];
    bit exempt[960];
    reg [2:0] stripe_mask[960];
    reg [7:0] edge_gain[960],green_lut[2048],rb_lut[2048];
    bit cut[960];
    initial begin
        $readmemh("crt_tone_green.hex",green_lut);
        $readmemh("crt_tone_rb.hex",rb_lut);
    end
`ifdef SNES
    `define PHOSPHORS reference.phosphor_path.phosphors
    `define EDGES reference.phosphor_path.edges
`else
    `define PHOSPHORS reference.phosphors
    `define EDGES reference.edges
`endif
    // Apply the old converter's screen-space mask and edge controls to the
    // independently reconstructed RGB triplet in the mixed-effects test.
    function automatic [23:0] finished(input [23:0] pixel,input int col,input reg [31:0] settings);
        reg [1:0] gamma_mode,temp_mode;
        reg attenuate;
        int address,sample;
        gamma_mode=settings[25:24];temp_mode=settings[27:26];
        for(int ch=0;ch<3;ch++)begin
            attenuate=ch==2 ? temp_mode==2 : ch==1 ? temp_mode!=0 : temp_mode==1;
            address={gamma_mode,attenuate,pixel[8*ch+:8]};
            sample=ch==1 ? green_lut[address] : rb_lut[address];
            if(!stripe_mask[col][ch])sample=sample>>1;
            finished[8*ch+:8]=cut[col] ? 8'h30 : (sample*edge_gain[col])>>7;
        end
    endfunction
    integer off_clocks=0,checked=0,left_changes=0,right_changes=0,protected_count=0,center_count=0;
    task automatic frame(input reg [31:0] word_in,input bit on,input bit capture,input bit downstream,input bit short_scan=0);
        int fd,ref_fd,px,prev_col,next_col;
        reg [23:0] expected,previous_pixel,next_pixel;
        requested=word_in;
        if(capture)begin
            do @(negedge pclk);while(x!=0 || y!=0 || dut.crt_config_active!==word_in);
        end else begin
            wait(applied==word_in && old_applied==(word_in & ~CONV_BIT));
            do @(negedge pclk);while(x!=0 || y!=(short_scan ? 83 : 0));
        end
        fd=0;ref_fd=0;
        if(capture && $test$plusargs("capture"))begin
            fd=$fopen("converged.ppm","wb");ref_fd=$fopen("aligned.ppm","wb");
            if(!fd || !ref_fd)$fatal(1,"capture");
            $fwrite(fd,"P6\n960 720\n255\n");$fwrite(ref_fd,"P6\n960 720\n255\n");
        end
        repeat(1650*(short_scan ? 3 : 750))begin
            if(dut.cx!==reference.cx || dut.cy!==reference.cy)$fatal(1,"raster changed");
            if(!on)begin
                if(dut.rgb!==reference.rgb)$fatal(1,"OFF x=%0d y=%0d got=%h prior=%h",x,y,dut.rgb,reference.rgb);
                off_clocks++;
            end else if(x>=160 && x<1120 && y<720)begin
                px=x-160;
                games[px]=game_ref;measured_games[px]=game_dut;
                reference_rgb[px]=reference.rgb;measured_rgb[px]=dut.rgb;exempt[px]=covered || rim;
                stripe_mask[px]=`PHOSPHORS.full_strength;edge_gain[px]=`EDGES.gain;cut[px]=`EDGES.cut;
                if(fd)begin
                    $fwrite(fd,"%c%c%c",dut.rgb[23:16],dut.rgb[15:8],dut.rgb[7:0]);
                    $fwrite(ref_fd,"%c%c%c",reference.rgb[23:16],reference.rgb[15:8],reference.rgb[7:0]);
                end
                if(px==959)for(int i=0;i<960;i++)begin
                    prev_col=i==0?0:i-1;next_col=i==959?959:i+1;
                    previous_pixel=games[prev_col];next_pixel=games[next_col];expected=games[i];
                    if(i<240)begin expected[23:16]=next_pixel[23:16];expected[7:0]=previous_pixel[7:0];end
                    if(i>=720)begin expected[23:16]=previous_pixel[23:16];expected[7:0]=next_pixel[7:0];end
                    if(measured_games[i]!==expected)$fatal(1,"game word=%h col=%0d y=%0d got=%h want=%h old=%h",word_in,i,y,measured_games[i],expected,games[i]);
                    if(exempt[i] || (i>=240 && i<720))begin
                        if(measured_rgb[i]!==reference_rgb[i])$fatal(1,"protected or center changed");
                        if(exempt[i])protected_count++;else center_count++;
                    end else begin
                        if(downstream)expected=finished(expected,i,word_in);
                        if(measured_rgb[i]!==expected)$fatal(1,"final output differs col=%0d y=%0d got=%h want=%h",i,y,measured_rgb[i],expected);
                    end
                    if(measured_rgb[i]!=reference_rgb[i])begin
                        if(i<240)left_changes++;if(i>=720)right_changes++;
                    end
                    checked++;
                end
            end else if(dut.rgb!==reference.rgb)$fatal(1,"outside game x=%0d y=%0d",x,y);
            @(negedge pclk);
        end
        if(applied!==word_in)$fatal(1,"frame not acknowledged");
        if(fd)begin $fclose(fd);$fclose(ref_fd);end
    endtask
    localparam SURFACE=32'h75500000; // scan, mask, tone and screen-space effects
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        repeat(3*1650*750)@(negedge pclk);
        frame(RGB,0,0,0);
        frame(RGB|CONV_BIT,1,1,0);
        if(!left_changes || !right_changes || !center_count)$fatal(1,"missing edge or center coverage");
        $display("PASS plain convergence left=%0d right=%0d center=%0d",left_changes,right_changes,center_count);
        initial_flat=0;
        extras=1;osd_toggle=1;
        frame(COMPOSITE|CURVE_BIT|32'h88000|CONV_BIT,1,0,0);
        frame(COMPOSITE|SURFACE|CURVE_BIT|32'h88000|CONV_BIT,1,0,1);
        frame(COMPOSITE|SURFACE|CURVE_BIT|32'h88000,0,0,1);
        frame(CONV_BIT,0,0,0);
        frame(RGB,0,0,0);
        if(!protected_count)$fatal(1,"protected pixels missing");
        $display("PASS convergence OFF clocks=%0d ON pixels=%0d protected=%0d",off_clocks,checked,protected_count);
        for(int i=0;i<32;i++)begin
            frame(RGB|CONV_BIT|(32'(i[0])<<17)|(32'(i[1])<<19)|(32'(i[2])<<31)|
                  (32'(i[3])<<15)|(32'(i[4])<<14),1,0,0,1);
        end
        $display("PASS all 32 blur/scan/bleed/glow/curvature combinations, 92160 game pixels");
        $finish;
    end
    initial begin repeat(150*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule
