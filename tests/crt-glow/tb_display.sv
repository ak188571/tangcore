`timescale 1ns/1ps
module tb_display;
    localparam REV=`DISPLAY_REV;
`ifdef HAS_PREVIOUS_DISPLAY
    `define PREV_REV .CRT_REV(REV-1),
`else
    `define PREV_REV
`endif
    reg [31:0] previous_request=32'h10000;
    integer scene=0;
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
        if(y>=50 && y<90 && x>=40 && x<190)return x<110 ? 1 : 3;
        if(y>=99 && y<120 && (x==4 || x==248))return 1;
        if(y>=22 && y<40 && x>=60 && x<80 && scene==0)return 1;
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
    snes2hdmi #(.CRT_REV(REV),.BEAM_SPOT(1),.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(`PREV_REV .BEAM_SPOT(1),.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) reference(`PORTS(previous_request),.overscan_widths(widths),.crt_config_applied(old_applied));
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
    nes2hdmi #(.CRT_REV(REV),.BEAM_SPOT(1),.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(`PREV_REV .BEAM_SPOT(1),.PERSISTENCE(1),.BLOOM(1),.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) reference(`PORTS(previous_request),.overscan_widths(widths),.crt_config_applied(old_applied));
`endif

    `undef PORTS
    reg [10:0] x,y;
`ifdef SNES
    iosys_bl616 #(.CRT_REV(REV),.SUPPORT_SPOT(1),.SUPPORT_PERSISTENCE(1),.SUPPORT_BLOOM(1),.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1),.SUPPORT_CRT(1),.SUPPORT_ROMXFR(1)) capabilities();
`else
    iosys_bl616 #(.CRT_REV(REV),.SUPPORT_SPOT(1),.SUPPORT_PERSISTENCE(1),.SUPPORT_BLOOM(1),.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1)) capabilities();
`endif
    initial if(capabilities.CONF_STR[63:0]!={";CRTADV",8'(48+REV)})$fatal(1,"missing core capability");
    reg covered;
    always @(posedge pclk)begin
        x<=dut.cx;y<=dut.cy;
`ifdef SNES
        covered<=dut.osd_pixel || dut.load_pixel;
`else
        covered<=dut.osd_pixel;
`endif
    end

    reg [15:0] receiver_state=1;
    reg [3:0] interference;
    always @(posedge pclk)begin
        interference<=(((dut.cx+dut.cy)%16)>=8 ? 8 : 0)+(receiver_state%8);
        receiver_state<=resetn ? (receiver_state*2)+(^(receiver_state & 16'hb400)) : 1;
    end
    reg [23:0] base_field[0:691199];
    function automatic int focused_sample(input int u,v,ch,input bit soften);
        int c,l,r;
        c=base_field[v*960+u][ch*8+:8];
        l=base_field[v*960+(u==0?u:u-1)][ch*8+:8];
        r=base_field[v*960+(u==959?u:u+1)][ch*8+:8];
        return soften && (v<96 || v>=624 || u<144 || u>=816) ? (l+2*c+r+2)/4 : c;
    endfunction
    `ifdef DISPLAY_TEST_4
`ifdef SNES
    localparam FIELD_ROWS=224;
    reg [7:0] stored_y;
    always @(posedge clk)stored_y<=ys[7:0];
    wire [15:0] source_address={stored_y,reference.mem_portA_addr[7:0]};
    wire [23:0] source_color={reference.mem_portA_wdata[4:0],3'b0,
        reference.mem_portA_wdata[9:5],3'b0,reference.mem_portA_wdata[14:10],3'b0};
`else
    localparam FIELD_ROWS=240;
    wire [15:0] source_address=reference.mem_portA_addr;
    wire [23:0] source_color=reference.NES_PALETTE[reference.mem_portA_wdata];
`endif
    reg [23:0] field_peaks[0:65535];
    reg first_write=0,full_field=0;
    integer checked_writes=0;
    always @(posedge clk)begin
        if(!resetn || !(applied[16] && applied[10]))begin first_write<=0;full_field<=0;end
        else if(reference.mem_portA_we)begin
            if(source_address==0) first_write<=1;
            if(source_address==FIELD_ROWS*256-1 && first_write) full_field<=1;
        end
        if(reference.mem_portA_we)begin
            for(int ch=0;ch<3;ch++)begin
                int peak,intensity,remaining,fresh,stored;
                peak=full_field ? int'(field_peaks[source_address][ch*8+:8])/32 : 0;
                intensity=applied[4] ? (ch+1)*8 : 16;
                remaining=peak*intensity;fresh=source_color[ch*8+:8];
                stored=fresh>remaining ? fresh : remaining;
                field_peaks[source_address][ch*8+:8]<=stored;
                if(full_field && applied[16] && applied[10])begin
                    if(dut.persistence_path.decay.next_peak[ch*3+:3]!==3'(stored/32) ||
                       dut.persistence_path.decay.tail[ch*3+:3]!==3'(remaining>fresh ? peak : 0))
                        $fatal(1,"native afterglow address=%0d channel=%0d",source_address,ch);
                    checked_writes++;
                end
            end
        end
    end
    `endif
    reg [4:0] decay_seen=0;
    reg [7:0] last_probe=255;
    integer equal_clocks=0, model_pixels=0, protected_pixels=0, changed=0;
    localparam WIDE=32'h100, MASK=32'h00c00000;
    // kind 0 compares both converters everywhere, kind 1 models the mask.
    task automatic frame(input reg [31:0] cfg,old_cfg,input int kind,cap);
        int fd,ref_fd,count,pitch,tx,triad,primary;
        reg [23:0] expected;
        requested=cfg;previous_request=old_cfg;
        while(x!=0 || y!=0 || dut.crt_config_active!==cfg ||
              reference.crt_config_active!==old_cfg)@(negedge pclk);
        fd=0;ref_fd=0;count=0;
        if(cap>=0 && $test$plusargs("capture"))begin
            fd=$fopen(cap==0?"display-off.ppm":"display-on.ppm","wb");
            if(!fd)$fatal(1,"capture open");
            if(cap==1)begin
                ref_fd=$fopen("display-ref.ppm","wb");
                if(!ref_fd)$fatal(1,"reference capture open");
                $fwrite(ref_fd,"P6\n960 720\n255\n");
            end
            $fwrite(fd,"P6\n960 720\n255\n");
        end
        repeat(1650*750)begin
            expected=reference.rgb;
            if(cap==0 && x>=160 && x<1120 && y<720)base_field[y*960+x-160]=reference.rgb;
            if(x>=160 && x<1120 && y<720 && !covered)begin
                if(kind==1)begin
                    pitch=cfg[8]?2:1; tx=(x-160)/pitch;triad=tx/3;
                    primary=(tx+((cfg[23:22]==2 && y[0]) ? 1 : 0))%3;
                    for(int c=0;c<3;c++)
                        if(c!=2-primary || (cfg[23:22]==3 && y[0] && y[1]==triad[0]))
                            expected[c*8+:8]=reference.rgb[c*8+:8]>>1;
                end
                if(kind==2)for(int c=0;c<3;c++)
                    expected[c*8+:8]=(int'(reference.rgb[c*8+:8])*120)/128+interference;
                if(kind==3)begin
                    int u,band,dir,tap;
                    u=x-160; band=(y<100 || y>=620)?360:(y<200 || y>=520)?224:96;
                    dir=cfg[5] ? (u<band ? 1 : u>=960-band ? -1 : 0) : 0;
                    for(int c=0;c<3;c++)begin
                        tap=u+(c==2?dir:c==0?-dir:0);
                        expected[c*8+:8]=focused_sample(tap<0?0:tap>959?959:tap,y,c,cfg[6]);
                    end
                end
                if(kind==4 && x>=375 && x<470 && y>=62 && y<143)begin
                    // Native white steps from peak 7. Each subsequent native
                    // raster quantizes the three independent decayed peaks.
                    case(dut.rgb)
                        24'ha87038: decay_seen[0]=1;
                        24'h783008: decay_seen[1]=1;
                        24'h481000: decay_seen[2]=1;
                        24'h300000: decay_seen[3]=1;
                        24'h180000: decay_seen[4]=1;
                        24'h0: ;
                        default: if(dut.rgb!==reference.rgb || dut.rgb[23:16]<224)
                            $fatal(1,"unexpected native decay %h",dut.rgb);
                    endcase
                    if(x==420 && y==100)begin
                        if(dut.rgb[23:16]>last_probe)$fatal(1,"afterglow increased after extinction");
                        last_probe=dut.rgb[23:16];
                    end
                    expected=dut.rgb;
                end
                if(kind==5)begin
                    for(int c=0;c<3;c++)begin
                        int a,b,divisor;
                        a=reference.rgb[c*8+:8];b=c==1 ? reference.rgb[23:16] : reference.rgb[15:8];
                        divisor=c==1?16:8;expected[c*8+:8]=a-a/divisor+b/divisor;
                        if(cfg[23:22]==3)begin
                            int stripe;
                            stripe=(x-160)/(cfg[8]?2:1);
                            if(c!=2-stripe%3 || (y[0] && y[1]==((stripe/3)%2)))
                                expected[c*8+:8]=expected[c*8+:8]>>1;
                        end
                    end
                end
                if(kind!=0)model_pixels++;
                if(dut.rgb!==reference.rgb)count++;
            end else if(covered)protected_pixels++;
            if(dut.rgb!==expected)$fatal(1,"mode %0d cfg %h pixel %0d,%0d got=%h expected=%h old=%h",kind,cfg,x,y,dut.rgb,expected,reference.rgb);
            if(kind==0)equal_clocks++;
            if(fd && x>=160 && x<1120 && y<720)$fwrite(fd,"%c%c%c",dut.rgb[23:16],dut.rgb[15:8],dut.rgb[7:0]);
            if(ref_fd && x>=160 && x<1120 && y<720)$fwrite(ref_fd,"%c%c%c",reference.rgb[23:16],reference.rgb[15:8],reference.rgb[7:0]);
            @(negedge pclk);
        end
        changed+=count;
        if(kind && kind!=4 && !count)$fatal(1,"no visible change");
        if(fd)$fclose(fd);if(ref_fd)$fclose(ref_fd);
        if(applied!==cfg || old_applied!==old_cfg)$fatal(1,"frame ACK");
    endtask
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        repeat(5*1650*750)@(negedge pclk);
        frame(RGB,RGB,0,0);
        frame(RGB|32'h80000,RGB|32'h80000,0,-1);
        frame(RGB|SPOT|GLOW|32'h00880000,RGB|SPOT|GLOW|32'h00880000,0,-1);
        frame(32'hffbffe00,32'hffbffe00,0,-1);
        frame(32'h00000100,0,0,-1);
`ifdef DISPLAY_TEST_1
        frame(RGB|MASK,RGB,1,-1);
        frame(RGB|MASK|WIDE,RGB,1,1);
        frame(RGB|32'h00400100,RGB,1,-1);
        extras=1;osd_toggle=1;
        frame(RGB|32'h00800100,RGB,1,-1);
        frame(RGB,RGB,0,-1);
`endif
`ifdef DISPLAY_TEST_2
        frame(COMPOSITE|NTSC,COMPOSITE|NTSC,0,0);
        frame(COMPOSITE|NTSC|32'h80,COMPOSITE|NTSC,2,1);
        extras=1;osd_toggle=1;
        frame(COMPOSITE|NTSC|32'h80,COMPOSITE|NTSC,2,-1);
        frame(RGB|MASK|WIDE,RGB|MASK|WIDE,0,-1);
`endif
`ifdef DISPLAY_TEST_3
        frame(RGB|32'h40,RGB,3,-1);
        frame(RGB|CONV_BIT|32'h20,RGB,3,-1);
        frame(RGB|CONV_BIT|32'h60,RGB,3,1);
        extras=1;osd_toggle=1;
        frame(RGB|CONV_BIT|32'h60,RGB,3,-1);
        frame(COMPOSITE|NTSC|32'h80,COMPOSITE|NTSC|32'h80,0,-1);
`endif
`ifdef DISPLAY_TEST_4
        repeat(4)frame(RGB|PERSISTENCE|32'h10,RGB|PERSISTENCE,0,-1);
        scene=1;frame(RGB|PERSISTENCE|32'h10,RGB|PERSISTENCE,4,1);
        repeat(7)frame(RGB|PERSISTENCE|32'h10,RGB|PERSISTENCE,4,-1);
        if(checked_writes<256*FIELD_ROWS*3)$fatal(1,"native write coverage");
        $display("PASS native decay channel writes=%0d",checked_writes);
        if(decay_seen!=31)$fatal(1,"missing native decay levels %b",decay_seen);
        extras=1;osd_toggle=1;frame(RGB,RGB,0,-1);
`endif
`ifdef DISPLAY_TEST_5
        frame(RGB|32'h8,RGB,5,1);
        frame(RGB|MASK|WIDE|32'h8,RGB,5,-1);
        frame(32'h0000fff8,0,0,-1);
        frame(RGB|MASK|WIDE|SPOT|32'h60|CONV_BIT,RGB|MASK|WIDE|SPOT|32'h60|CONV_BIT,0,-1);
        extras=1;osd_toggle=1;frame(RGB|32'h8,RGB,5,-1);
        frame(COMPOSITE|NTSC|32'h80|PERSISTENCE|32'h10,COMPOSITE|NTSC|32'h80|PERSISTENCE|32'h10,0,-1);
`endif
        if(!protected_pixels || !changed)$fatal(1,"missing protected/effect coverage");
        $display("PASS display revision=%0d off_clocks=%0d model_pixels=%0d protected=%0d changed=%0d",REV,equal_clocks,model_pixels,protected_pixels,changed);
        $finish;
    end
    initial begin repeat(70*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule
