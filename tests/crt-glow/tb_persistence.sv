`timescale 1ns/1ps
module tb_persistence;
    reg clk=0, pclk=0, resetn=0;
`ifdef SNES
    always #23.273 clk=~clk;   // 21.484 MHz SNES master clock
    always #6.734 pclk=~pclk;  // 74.25 MHz HDMI pixel clock
`else
    always #23.264 clk=~clk;
    always #6.734 pclk=~pclk;
`endif
    reg [31:0] requested=32'h00010000;
    localparam PERSISTENCE=32'h400;
    localparam BLOOM=32'h800;
    localparam GLOW=32'h8000;
    localparam NTSC=32'h1000;
    localparam CONV_BIT=32'h2000;
    localparam CURVE_BIT=32'h4000;
    localparam RGB=32'h00010000, COMPOSITE=32'h80030000;
    wire [31:0] widths=32'h03050709;
    wire [31:0] applied, old_applied;
    reg osd_toggle=0;
    reg extras=0;
    bit initial_flat=1;
    integer writer_epoch=0;
    integer scene=0;
    // Two moving white and coloured rectangles, plus a stationary dim patch.
    function automatic int pattern(input integer x,y);
        if(y>=98 && y<110 && ((scene==0 && x>=76 && x<85) ||
                               (scene==1 && x>=96 && x<105))) return 1;
        if(y>=138 && y<145 && scene==0 && x>=110 && x<120) return 3;
        if(x>=138 && x<154 && y>=112 && y<130) return 2;
        return 0;
    endfunction
    function automatic [5:0] nes_code(input integer x,y);
        case(pattern(x,y)) 1:return 48;2:return 0;3:return 38;default:return 13;endcase
    endfunction
    function automatic [14:0] snes_code(input integer x,y);
        case(pattern(x,y)) 1:return 15'h7fff;2:return {3{5'd10}};3:return 15'h001f;default:return 0;endcase
    endfunction
    wire [23:0] oracle_rgb;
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
    wire [14:0] color=snes_code(xs/2,ys);
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.dotclk(dotclk),.hblank(hblank),.vblank(ys>=224),.rgb5(color),.xs(xs),.ys(ys),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.audio_l(16'h1234),.audio_r(16'h5678),.audio_ready(dotclk),.snes_refresh(refresh),.clk_pixel(pclk),.clk_5x_pixel(pclk),.locked(1'b1),.load_status(extras ? 5'd7 : 5'd0)
    snes2hdmi #(.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) reference(`PORTS(requested & ~PERSISTENCE),.overscan_widths(widths),.crt_config_applied(old_applied));
    oracle_video #(.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) model(`PORTS(requested & ~PERSISTENCE),.overscan_widths(widths),.crt_config_applied(),.oracle_rgb(oracle_rgb));
    always @(negedge clk)if(initial_flat && resetn && dut.pause_snes_for_frame_sync!==reference.pause_snes_for_frame_sync)
        $fatal(1,"flat-mode SNES pause timing changed");
`else
    reg [8:0] cycle=0,scanline=0; reg [1:0] dot_phase=0;
    always @(posedge clk)dot_phase<=dot_phase+1'b1;
    always @(posedge clk) begin
        if(dot_phase==0)begin
            if(cycle==340)begin
                cycle<=0;
                if(scanline==261)writer_epoch++;
                scanline<=scanline==261?0:scanline+1'b1;
            end else cycle<=cycle+1'b1;
        end
    end
    wire [5:0] color=nes_code(cycle,scanline-8);
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.color(color),.cycle(cycle),.scanline(scanline),.sample(16'h1234),.aspect_8x7(1'b0),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.clk_pixel(pclk),.clk_5x_pixel(pclk)
    nes2hdmi #(.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) reference(`PORTS(requested & ~PERSISTENCE),.overscan_widths(widths),.crt_config_applied(old_applied));
    oracle_video #(.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) model(`PORTS(requested & ~PERSISTENCE),.overscan_widths(widths),.crt_config_applied(),.oracle_rgb(oracle_rgb));
`endif

    `undef PORTS
    reg [10:0] x,y;
`ifdef SNES
    iosys_bl616 #(.SUPPORT_PERSISTENCE(1),.SUPPORT_BLOOM(1),.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1),.SUPPORT_CRT(1),.SUPPORT_ROMXFR(1)) capabilities();
`else
    iosys_bl616 #(.SUPPORT_PERSISTENCE(1),.SUPPORT_BLOOM(1),.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1)) capabilities();
`endif
    initial if(capabilities.CONF_STR[127:0]!=";CRTBLM1;CRTPRS1")$fatal(1,"missing core capability");
    reg covered;
    always @(posedge pclk)begin
        x<=dut.cx;y<=dut.cy;
`ifdef SNES
        covered<=dut.osd_pixel || dut.load_pixel;
`else
        covered<=dut.osd_pixel;
`endif
    end


`ifdef SNES
    localparam HEIGHT=224, DISPLAY_BITS=13, SPATIAL_DELAY=1;
    reg [7:0] writer_y;
    always @(posedge clk) writer_y<=ys[7:0];
    wire [15:0] full_address={writer_y,reference.mem_portA_addr[7:0]};
    wire [23:0] native_pixel={reference.mem_portA_wdata[4:0],3'b0,
        reference.mem_portA_wdata[9:5],3'b0,reference.mem_portA_wdata[14:10],3'b0};
`else
    localparam HEIGHT=240, DISPLAY_BITS=16, SPATIAL_DELAY=4;
    wire [15:0] full_address=reference.mem_portA_addr;
    wire [23:0] native_pixel=reference.NES_PALETTE[reference.mem_portA_wdata];
`endif
    // Independent oracle: retain eight-bit channel peaks. At each real game
    // write, halve the previous peak and quantize it to multiples of sixteen.
    reg [23:0] peaks[0:65535], tails[0:(1<<DISPLAY_BITS)-1];
    reg seen_first=0, complete=0;
    always @(posedge clk) begin
        if(!resetn || !(applied[16] && applied[10])) begin
            seen_first<=0;complete<=0;
        end else if(reference.mem_portA_we) begin
            if(full_address==0) seen_first<=1;
            if(seen_first && full_address==256*HEIGHT-1) complete<=1;
        end
        if(reference.mem_portA_we) begin
            for(int ch=0;ch<3;ch++) begin
                int now, decay;
                now=native_pixel[8*ch +: 8];
                decay=complete ? (int'(peaks[full_address][8*ch +: 8])/32)*16 : 0;
                peaks[full_address][8*ch +: 8]<=now>decay ? now : decay;
                tails[reference.mem_portA_addr][8*ch +: 8]<=decay>now ? decay : 0;
            end
        end
    end
    reg [23:0] trail[0:SPATIAL_DELAY];
    reg [1:0] sync_ready=0;
    reg valid=0;
    always @(posedge pclk)begin
        sync_ready<={sync_ready[0],complete};
        if(!resetn)valid<=0;
        else if(model.cx==0 && model.cy==0)valid<=sync_ready[1];
        trail[0]<=tails[model.mem_portB_addr];
        for(int i=1;i<=SPATIAL_DELAY;i++)trail[i]<=trail[i-1];
    end
    wire [23:0] aligned=model.bloom_enabled ? trail[SPATIAL_DELAY] : trail[0];
    for(genvar c=0;c<3;c++)begin
        wire [7:0] base=model.source_rgb[8*c +: 8];
        wire [7:0] residue=aligned[8*c +: 8];
        assign oracle_rgb[8*c +: 8]=valid && residue>base ? residue : base;
    end

    integer bypass=0,matched=0,changed=0,protected_pixels=0;
    integer samples[0:5];
    bit disable_midframe=0;
    task automatic frame(input reg [31:0] settings,input int capture);
        int fd;
        bit enabled;
        string fn;
        requested=settings;
        enabled=settings[16] && settings[10];
        while(x!=0 || y!=0 || dut.crt_config_active!==settings ||
              reference.crt_config_active!==(settings & ~PERSISTENCE) ||
              model.crt_config_active!==(settings & ~PERSISTENCE))@(negedge pclk);
        fd=0;
        if(capture>=0 && $test$plusargs("capture"))begin
            fn=$sformatf("decay%0d.ppm",capture);
            fd=$fopen(fn,"wb");
            if(!fd)$fatal(1,"cannot write capture");
            $fwrite(fd,"P6\n960 720\n255\n");
        end
        repeat(1650*750)begin
            if(disable_midframe && x==800 && y==72)requested=settings & ~PERSISTENCE;
            if(!enabled)begin
                if(dut.rgb!==reference.rgb)$fatal(1,"bypass %h at %0d,%0d got=%h expected=%h",settings,x,y,dut.rgb,reference.rgb);
                bypass++;
            end
            if(x>=160 && x<1120 && y<720)begin
                if(enabled)begin
                    if(dut.rgb!==model.rgb)$fatal(1,"afterglow %h at %0d,%0d got=%h expected=%h",settings,x,y,dut.rgb,model.rgb);
                    matched++;
                    if(dut.rgb!==reference.rgb)changed++;
                    if(covered)begin
                        if(dut.rgb!==reference.rgb)$fatal(1,"overlay");
                        protected_pixels++;
                    end
                end
                if(capture>=0 && x==461 && y==336)samples[capture]=dut.rgb[23:16];
                if(fd)$fwrite(fd,"%c%c%c",dut.rgb[23:16],dut.rgb[15:8],dut.rgb[7:0]);
            end
            @(negedge pclk);
        end
        if(fd)$fclose(fd);
        if(applied!==settings || old_applied!==(settings & ~PERSISTENCE))$fatal(1,"frame ACK");
    endtask
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        repeat(5*1650*750)@(negedge pclk);
        frame(RGB,-1);initial_flat=0;
        frame(RGB|BLOOM,-1);frame(COMPOSITE|NTSC|GLOW,-1);
        repeat(3)frame(RGB|PERSISTENCE,-1);
        frame(RGB|PERSISTENCE,0);
        scene=1;
        frame(RGB|PERSISTENCE,1);
        scene=2;
        for(int i=2;i<=5;i++)frame(RGB|PERSISTENCE,i);
        $display("White after turn-off: %0d %0d %0d %0d %0d %0d",samples[0],samples[1],samples[2],samples[3],samples[4],samples[5]);
        if(samples[0]<224 || samples[1]!=112 || samples[2]!=48 || samples[3]!=16 || samples[4]!=0 || samples[5]!=0)
            $fatal(1,"incorrect temporal decay");
        scene=0;repeat(3)frame(COMPOSITE|NTSC|GLOW|BLOOM|PERSISTENCE,-1);
        scene=1;frame(COMPOSITE|NTSC|GLOW|BLOOM|PERSISTENCE,-1);
        extras=1;osd_toggle=1;
        frame(32'hffdffc00,-1);scene=2;frame(32'hffdffc00,-1);
        frame(32'hffdff800,-1);frame(PERSISTENCE,-1);frame(RGB,-1);
        // Re-enable on a dark field. An earlier session must not reappear.
        repeat(3)frame(RGB|PERSISTENCE,-1);
        scene=0;frame(RGB|PERSISTENCE,-1);scene=2;disable_midframe=1;
        frame(RGB|PERSISTENCE,-1);disable_midframe=0;frame(RGB,-1);
        if(!protected_pixels || !changed)$fatal(1,"missing temporal/OSD coverage");
        $display("PASS Afterglow bypass=%0d matched=%0d changed=%0d protected=%0d",bypass,matched,changed,protected_pixels);
        $finish;
    end
    initial begin repeat(75*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule
