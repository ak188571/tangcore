`timescale 1ns/1ps
module tb_curve;
    reg clk=0, pclk=0, resetn=0;
`ifdef SNES
    always #23.273 clk=~clk;   // 21.484 MHz SNES master clock
    always #6.734 pclk=~pclk;  // 74.25 MHz HDMI pixel clock
`else
    always #23 clk=~clk;
    always #5 pclk=~pclk;
`endif
    reg [31:0] requested=32'h00010000;
    localparam CURVE_BIT=32'h4000;
    localparam RGB=32'h00010000, COMPOSITE=32'h80030000;
    wire [31:0] widths=0;
    wire [31:0] applied, old_applied;
    reg osd_toggle=0;
    reg extras=0;
    bit initial_flat=1;
    integer writer_epoch=0,display_epoch=0;
    function automatic bit grid(input integer x,y);
        return x%32==0 || y%28==0;
    endfunction
    function automatic [5:0] nes_code(input integer x,y);
        return grid(x,y) ? 6'd48 : 6'(16+((x/8+y/7)%10));
    endfunction
    function automatic [14:0] snes_code(input integer x,y,epoch);
        return grid(x,y) ? 15'h7fff : {5'(2+(x/8)%16),5'((y+epoch*7)%32),5'(4+(y/7)%16)};
    endfunction
`ifdef SNES
    reg [1:0] phase=0;
    reg [8:0] dot=0,ys=0;
    wire dotclk=phase[1];
    wire [8:0] xs={dot[7:0],dotclk};
    wire hblank=dot>=256;
    wire refresh=dot>=133 && dot<143;
    always @(posedge clk) if(!dut.pause_snes_for_frame_sync)begin
        phase<=phase+1'b1;
        if(phase==3)begin
            if(dot==340)begin
                dot<=0;
                if(ys==261)begin ys<=0;writer_epoch++;end else ys<=ys+1'b1;
            end else dot<=dot+1'b1;
        end
    end
    wire [14:0] color=snes_code(xs/2,ys,writer_epoch);
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.dotclk(dotclk),.hblank(hblank),.vblank(ys>=224),.rgb5(color),.xs(xs),.ys(ys),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.audio_l(16'h1234),.audio_r(16'h5678),.audio_ready(dotclk),.snes_refresh(refresh),.clk_pixel(pclk),.clk_5x_pixel(pclk),.locked(1'b1),.load_status(extras ? 5'd7 : 5'd0)
    snes2hdmi #(.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) reference(`PORTS(requested & ~CURVE_BIT),.overscan_widths(widths),.crt_config_applied(old_applied));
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
    nes2hdmi #(.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.GLOW(1),.OVERSCAN(1)) reference(`PORTS(requested & ~CURVE_BIT),.overscan_widths(widths),.crt_config_applied(old_applied));
`endif

    `undef PORTS
    reg [10:0] x,y;
`ifdef SNES
    iosys_bl616 #(.SUPPORT_CURVE(1),.SUPPORT_GLOW(1),.SUPPORT_CRT(1),.SUPPORT_ROMXFR(1)) capabilities();
`else
    iosys_bl616 #(.SUPPORT_CURVE(1),.SUPPORT_GLOW(1)) capabilities();
`endif
    initial if(capabilities.CONF_STR[127:0]!=";CRTGLO1;CRTCUR1")$fatal(1,"missing core capability");
    reg covered;
    always @(posedge pclk)begin
        x<=dut.cx;y<=dut.cy;
        if(dut.cx==0 && dut.cy==0)display_epoch<=writer_epoch;
`ifdef SNES
        covered<=dut.osd_pixel || dut.load_pixel;
`else
        covered<=dut.osd_pixel;
`endif
    end
    function automatic integer band(input integer p,length);
        integer d;d=2*p+1-length;
        return (14*d*d+length*length)/(2*length*length);
    endfunction
    function automatic integer source(input integer p,length,native,inset);
        return ((2*(p-inset)+1)*native)/(2*(length-2*inset));
    endfunction
    integer off_clocks=0,curve_pixels=0,rim_pixels=0,protected_pixels=0;
    integer warped_x=0,warped_y=0;
    task automatic frame(input reg [31:0] config_word,input integer test_kind,input string capture);
        integer fd,sx,sy,ix,iy,local_x;
        reg [14:0] native_rgb;
        reg [23:0] want;
        requested=config_word;
        if(test_kind==1)begin
            // Capture the very first frame that changes geometry, before the
            // acknowledgment reaches the native clock a few cycles later.
            do @(negedge pclk);while(x!=0 || y!=0 || dut.crt_config_active!==config_word);
        end else begin
            wait(applied==config_word);
            do @(negedge pclk);while(x!=0 || y!=0);
        end
        fd=0;
        if($test$plusargs("capture") && capture!="")begin
            fd=$fopen(capture,"wb");
            if(fd==0)$fatal(1,"cannot open frame");
            $fwrite(fd,"P6\n960 720\n255\n");
        end
        repeat(1650*750)begin
            if(dut.cx!==reference.cx || dut.cy!==reference.cy)$fatal(1,"HDMI raster moved");
            if(test_kind==0)begin
                if(dut.rgb!==reference.rgb)$fatal(1,"OFF x=%d y=%d got=%h prior=%h",x,y,dut.rgb,reference.rgb);
                off_clocks++;
            end else if(x>=160 && x<1120 && y<720)begin
                local_x=x-160;ix=2*band(y,720);iy=band(local_x,960);
                sx=source(local_x,960,256,ix);sy=source(y,720,224,iy);
                if(test_kind==1)begin
                    if(local_x<ix || local_x>=960-ix || y<iy || y>=720-iy)begin
                        want=24'h303030;rim_pixels++;
                    end else begin
`ifdef SNES
                        native_rgb=snes_code(sx,sy,display_epoch);
                        want={native_rgb[4:0],3'b0,native_rgb[9:5],3'b0,native_rgb[14:10],3'b0};
`else
                        want=reference.NES_PALETTE[nes_code(sx,sy)];
`endif
                        warped_x+=(sx!=source(local_x,960,256,0));
                        warped_y+=(sy!=source(y,720,224,0));
                    end
                    if(dut.rgb!==want)$fatal(1,"ON x=%0d y=%0d sx=%0d sy=%0d epoch=%0d got=%h want=%h",x,y,sx,sy,display_epoch,dut.rgb,want);
                    curve_pixels++;
                end else if(covered)begin
                    if(dut.rgb!==reference.rgb)$fatal(1,"OSD/load text moved");
                    protected_pixels++;
                end
            end
            if(fd && x>=160 && x<1120 && y<720)$fwrite(fd,"%c%c%c",dut.rgb[23:16],dut.rgb[15:8],dut.rgb[7:0]);
            @(negedge pclk);
        end
        if(applied!==config_word)$fatal(1,"frame not acknowledged");
        if(fd)$fclose(fd);
    endtask
    // Check the actual framebuffer address and rim alignment with every
    // combination of fetch delays, including the longest 13-clock prefetch.
    integer fetch_checks=0;
    task automatic check_prefetch(input bit blur,scan,bleed,glow);
        integer advance,px,py,ix,iy,sx,sy;
        reg [31:0] word_to_send;
        word_to_send=RGB|CURVE_BIT|(32'(blur)<<17)|(32'(scan)<<19)|
                     (32'(bleed)<<31)|(32'(glow)<<15);
        advance=(blur?3:scan?1:0)+(bleed?4:0)+(glow?6:0);
        requested=word_to_send;wait(applied==word_to_send);
        do @(negedge pclk);while(dut.cx!=140 || dut.cy!=21);
        repeat(1650)begin
            px=int'(dut.cx)+1+advance-160;py=dut.cy;
            if(px>=0 && px<960)begin
                ix=2*band(py,720);iy=band(px,960);
                sx=source(px,960,256,ix);sy=source(py,720,224,iy);
                sx=sx<0?0:sx>255?255:sx;
                sy=sy<0?0:sy>223?223:sy;
`ifdef SNES
                if(dut.mem_portB_addr!==13'((sy%32)*256+sx))$fatal(1,"SNES curved prefetch");
`else
                if(dut.mem_portB_addr!==16'((sy+8)*256+sx))$fatal(1,"NES curved prefetch");
`endif
                fetch_checks++;
            end
            px=int'(dut.cx)-160;
            if(px>=0 && px<960)begin
                ix=2*band(py,720);iy=band(px,960);
                if(dut.curve_rim!==(px<ix || px>=960-ix || py<iy || py>=720-iy))$fatal(1,"curved rim misaligned");
            end
            @(negedge pclk);
        end
    endtask
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        repeat(3*1650*750)@(negedge pclk);
        frame(RGB,0,"flat.ppm");
        do @(negedge pclk);while(x!=473 || y!=348);
        initial_flat=0;
        frame(RGB|CURVE_BIT,1,"curve.ppm");
        frame(CURVE_BIT,0,"");frame(COMPOSITE|32'h8000,0,"");
        extras=1;osd_toggle=1;
        frame(COMPOSITE|32'h8000|CURVE_BIT,2,"");
        frame(RGB,0,"");
        if(!warped_x || !warped_y || !rim_pixels || !protected_pixels)$fatal(1,"incomplete coverage");
        for(int i=0;i<16;i++)check_prefetch(i[0],i[1],i[2],i[3]);
        if(fetch_checks!=16*960)$fatal(1,"missing prefetch case");
        $display("PASS 16 CRT prefetch combinations: %0d addresses",fetch_checks);
        $display("PASS curvature OFF=%0d ON=%0d rim=%0d source_x_changed=%0d source_y_changed=%0d overlay=%0d",off_clocks,curve_pixels,rim_pixels,warped_x,warped_y,protected_pixels);
        $finish;
    end
    initial begin repeat(75*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule
