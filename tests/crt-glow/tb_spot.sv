`timescale 1ns/1ps
module tb_spot;
    reg clk=0, pclk=0, resetn=0;
`ifdef SNES
    always #23.273 clk=~clk;   // 21.484 MHz SNES master clock
    always #6.734 pclk=~pclk;  // 74.25 MHz HDMI pixel clock
`else
    always #23.264 clk=~clk;
    always #6.734 pclk=~pclk;
`endif
    reg [31:0] requested=32'h00010000;
    localparam SPOT=32'h200;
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
    // Native 3x5 score glyphs (808), one-dot strokes and edge markers.
    function automatic int pattern(input integer x,y);
        reg [10:0] glyph_row;
        case(y)
            100,104: glyph_row=11'b111_0_111_0_111;
            101,103: glyph_row=11'b101_0_101_0_101;
            102:     glyph_row=11'b111_0_101_0_111;
            default: glyph_row=0;
        endcase
        if(x>=86 && x<=96 && glyph_row[96-x])return 1;
        if(y>=108 && y<118 && x==92)return 1;
        if(y==113 && x>=97 && x<106)return 1;
        if(y>=108 && y<118 && x==109)return 2;
        if(y>=108 && y<118 && x==112)return 3;
        if((x==0 || x==255) && y>=80 && y<90)return 1;
        return 0;
    endfunction
    function automatic [5:0] nes_code(input integer x,y);
        case(pattern(x,y)) 1:return 48;2:return 0;3:return 38;default:return 13;endcase
    endfunction
    function automatic [14:0] snes_code(input integer x,y);
        case(pattern(x,y)) 1:return 15'h7fff;2:return {3{5'd10}};3:return 15'h001f;default:return 0;endcase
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
                raster_y<=raster_y==261 ? 0 : raster_y+1'b1;
            end else dot<=dot+1'b1;
        end
    end
    wire [14:0] color=snes_code(xs/2,ys);
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.dotclk(dotclk),.hblank(hblank),.vblank(ys>=224),.rgb5(color),.xs(xs),.ys(ys),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.audio_l(16'h1234),.audio_r(16'h5678),.audio_ready(dotclk),.snes_refresh(refresh),.clk_pixel(pclk),.clk_5x_pixel(pclk),.locked(1'b1),.load_status(extras ? 5'd7 : 5'd0)
    snes2hdmi #(.CRT_REV(5),.BEAM_SPOT(1),.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) reference(`PORTS(requested & ~SPOT),.overscan_widths(widths),.crt_config_applied(old_applied));
    always @(negedge clk)if(resetn && dut.pause_snes_for_frame_sync!==reference.pause_snes_for_frame_sync)
        $fatal(1,"SNES pause timing changed");
`else
    reg [8:0] cycle=0,scanline=0; reg [1:0] dot_phase=0;
    always @(posedge clk)dot_phase<=dot_phase+1'b1;
    always @(posedge clk) begin
        if(dot_phase==0)begin
            if(cycle==340)begin
                cycle<=0;
                scanline<=scanline==261?0:scanline+1'b1;
            end else cycle<=cycle+1'b1;
        end
    end
    wire [5:0] color=nes_code(cycle,scanline-8);
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.color(color),.cycle(cycle),.scanline(scanline),.sample(16'h1234),.aspect_8x7(1'b0),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.clk_pixel(pclk),.clk_5x_pixel(pclk)
    nes2hdmi #(.CRT_REV(5),.BEAM_SPOT(1),.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) reference(`PORTS(requested & ~SPOT),.overscan_widths(widths),.crt_config_applied(old_applied));
`endif

    `undef PORTS
    reg [10:0] x,y;
`ifdef SNES
    iosys_bl616 #(.SUPPORT_SPOT(1),.SUPPORT_PERSISTENCE(1),.SUPPORT_BLOOM(1),.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1),.SUPPORT_CRT(1),.SUPPORT_ROMXFR(1)) capabilities();
`else
    iosys_bl616 #(.SUPPORT_SPOT(1),.SUPPORT_PERSISTENCE(1),.SUPPORT_BLOOM(1),.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1)) capabilities();
`endif
    initial if(capabilities.CONF_STR[127:0]!=";CRTPRS1;CRTSPT1")$fatal(1,"missing core capability");
    reg covered;
    always @(posedge pclk)begin
        x<=dut.cx;y<=dut.cy;
`ifdef SNES
        covered<=dut.osd_pixel || dut.load_pixel;
`else
        covered<=dut.osd_pixel;
`endif
    end
    reg [23:0] baseline[0:691199];
    integer bypass=0, profile_checks=0, protected_pixels=0, mixed_differences=0;
    function automatic int shoulder(input int c,input bit outer);
        int w;
        w=c<128 ? 0 : c/2 + (c>=192 ? c/8 : 0);
        return outer ? w/2 : w;
    endfunction
    task automatic frame(input reg [31:0] settings, input int capture);
        int fd,i,l,r,c,w,expected,width_at_half,glyph_coverage;
        bit outer,enabled;
        requested=settings;
        enabled=settings[9] && settings[16];
        while(x!=0 || y!=0 || dut.crt_config_active!==settings ||
              reference.crt_config_active!==(settings & ~SPOT))@(negedge pclk);
        fd=0; width_at_half=0; glyph_coverage=0;
        if(capture>=0 && $test$plusargs("capture"))begin
            fd=$fopen(capture==0?"spot-off.ppm":"spot-on.ppm","wb");
            if(!fd)$fatal(1,"cannot capture");
            $fwrite(fd,"P6\n960 720\n255\n");
        end
        repeat(1650*750)begin
            if(!enabled)begin
                if(dut.rgb!==reference.rgb)$fatal(1,"bypass %h @ %0d,%0d %h/%h",settings,x,y,dut.rgb,reference.rgb);
                bypass++;
            end
            if(x>=160 && x<1120 && y<720)begin
                i=y*960+x-160;
                if(capture>=0)begin
                    // Both palettes put white above 224 and every shoulder on a
                    // central scanline above 127. A dimmer outer wing stays below.
                    if(y==349 && x>=500 && x<514 && dut.rgb[23:16]>=128)width_at_half++;
                    if(y>=318 && y<342 && x>=478 && x<529 && dut.rgb[23:16]>=128)glyph_coverage++;
                end
                if(capture==0)baseline[i]=reference.rgb;
                if(capture==1)begin
                    if(reference.rgb!==baseline[i])$fatal(1,"unstable reference scene");
                    outer=reference.ycnt<160 || reference.ycnt>=560;
                    for(int ch=0;ch<3;ch++)begin
                        l=x>160 ? baseline[i-1][ch*8+:8] : 0;
                        r=x<1119 ? baseline[i+1][ch*8+:8] : 0;
                        c=baseline[i][ch*8+:8];
                        w=shoulder(l>r?l:r,outer);
                        expected=outer ? c-c/4 : c;
                        if(w>expected)expected=w;
                        if(dut.rgb[ch*8+:8]!==expected[7:0])
                            $fatal(1,"profile @ %0d,%0d ch%0d l/c/r=%0d/%0d/%0d got=%0d expected=%0d phase=%0d",x,y,ch,l,c,r,dut.rgb[ch*8+:8],expected,reference.ycnt);
                    end
                    profile_checks++;
                end
                if(enabled && covered)begin
                    if(dut.rgb!==reference.rgb)$fatal(1,"overlay");
                    protected_pixels++;
                end
                if(enabled && capture<0 && dut.rgb!==reference.rgb)mixed_differences++;
                if(fd)$fwrite(fd,"%c%c%c",dut.rgb[23:16],dut.rgb[15:8],dut.rgb[7:0]);
            end else if(dut.rgb!==reference.rgb)$fatal(1,"border");
            @(negedge pclk);
        end
        if(fd)$fclose(fd);
        if(capture>=0)begin
            if(width_at_half!=(capture==0 ? 4 : 6) || glyph_coverage!=(capture==0 ? 462 : 544))
                $fatal(1,"stroke width %0d, 808 area %0d, capture=%0d",width_at_half,glyph_coverage,capture);
        end
        if(applied!==settings || old_applied!==(settings & ~SPOT))$fatal(1,"frame ACK");
    endtask
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        repeat(5*1650*750)@(negedge pclk);
        frame(RGB,0);frame(RGB|SPOT,1);
        frame(SPOT,-1);frame(COMPOSITE|NTSC|GLOW,-1);
        extras=1;osd_toggle=1;
        frame(32'hff9ffc00,-1);frame(32'hff9ffe00,-1);frame(32'hff9ffc00,-1);
        extras=0;osd_toggle=0;frame(RGB,-1);
        if(!mixed_differences || !protected_pixels || profile_checks!=960*720)$fatal(1,"missing coverage");
        $display("PASS spot bypass=%0d profile=%0d protected=%0d mixed_changed=%0d",bypass,profile_checks,protected_pixels,mixed_differences);
        $finish;
    end
    initial begin repeat(40*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule
