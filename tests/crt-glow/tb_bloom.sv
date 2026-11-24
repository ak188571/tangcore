`timescale 1ns/1ps
module tb_bloom;
    reg clk=0, pclk=0, resetn=0;
`ifdef SNES
    always #23.273 clk=~clk;   // 21.484 MHz SNES master clock
    always #6.734 pclk=~pclk;  // 74.25 MHz HDMI pixel clock
`else
    always #23.264 clk=~clk;
    always #6.734 pclk=~pclk;
`endif
    reg [31:0] requested=32'h00010000;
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
    bit moving=0;
    function automatic int pattern(input integer x,y);
        if(y==104 && (x==80 || x==100))
            return moving ? ((writer_epoch%3==0 && x==80) || (writer_epoch%3==1 && x==100)) : x==80;
        if((x>=160 && x<172 && y>=98 && y<110) ||
           (x<3 && y<3) || (x>=254 && y>=221))return 1; // white
        if(x>=205 && x<228 && y>=91 && y<120)return 2; // below threshold
        if(x>=112 && x<=124 && y>140 && y<182)return 3;
        return 0;
    endfunction
    function automatic [5:0] nes_code(input integer x,y);
        case(pattern(x,y)) 1:return 48;2:return 0;3:return 38;default:return 13;endcase
    endfunction
    function automatic [14:0] snes_code(input integer x,y);
        case(pattern(x,y)) 1:return 15'h7fff;2:return {3{5'd10}};3:return 15'h03ff;default:return 0;endcase
    endfunction
    wire [23:0] oracle_rgb;
    wire field_verified;
    bloom_field_check field_check(.clk(clk),.pclk(pclk),.done(field_verified));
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
    prior_video #(.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) reference(`PORTS(requested & ~BLOOM),.overscan_widths(widths),.crt_config_applied(old_applied));
    oracle_video #(.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) model(`PORTS(requested & ~BLOOM),.overscan_widths(widths),.crt_config_applied(),.oracle_rgb(oracle_rgb));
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
    prior_video #(.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) reference(`PORTS(requested & ~BLOOM),.overscan_widths(widths),.crt_config_applied(old_applied));
    oracle_video #(.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) model(`PORTS(requested & ~BLOOM),.overscan_widths(widths),.crt_config_applied(),.oracle_rgb(oracle_rgb));
`endif

    `undef PORTS
    reg [10:0] x,y;
`ifdef SNES
    iosys_bl616 #(.SUPPORT_BLOOM(1),.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1),.SUPPORT_CRT(1),.SUPPORT_ROMXFR(1)) capabilities();
`else
    iosys_bl616 #(.SUPPORT_BLOOM(1),.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1)) capabilities();
`endif
    initial if(capabilities.CONF_STR[127:0]!=";CRTNTC1;CRTBLM1")$fatal(1,"missing core capability");
    reg covered;
    always @(posedge pclk)begin
        x<=dut.cx;y<=dut.cy;
`ifdef SNES
        covered<=dut.osd_pixel || dut.load_pixel;
`else
        covered<=dut.osd_pixel;
`endif
    end

    // A direct matrix convolution over the source image. Independent of the
    // streaming filter, its pipeline, line RAM, padding, and output addressing.
`ifdef SNES
    localparam H=224;
    wire [7:0] model_row=model.curve_enabled ? model.curve_y[7:0] : model.yy;
`else
    localparam H=240;
    wire [7:0] model_row=model.mem_portB_addr[15:8];
`endif
    reg [5:0] lightmap[0:256*H-1];
    function automatic int bright(input int xx,yy);
        reg [23:0] rgb;
        reg [14:0] code;
        int ysum;
        if(xx<0 || xx>=256 || yy<0 || yy>=H)return 0;
`ifdef SNES
        code=snes_code(xx,yy);rgb={code[4:0],3'b0,code[9:5],3'b0,code[14:10],3'b0};
`else
        rgb=reference.NES_PALETTE[nes_code(xx,yy-8)];
`endif
        ysum=int'(rgb[23:20])+2*int'(rgb[15:12])+int'(rgb[7:4]);
        return ysum<32 ? 0 : (ysum-32)/4;
    endfunction
    initial begin
        int total,wx,wy;
        #1;
        for(int yy=0;yy<H;yy++)for(int xx=0;xx<256;xx++)begin
            total=0;
            for(int dy=-2;dy<=2;dy++)for(int dx=-2;dx<=2;dx++)begin
                wx=dx<0?3+dx:3-dx;wy=dy<0?3+dy:3-dy;
                total+=bright(xx+dx,yy+dy)*wx*wy;
            end
            lightmap[yy*256+xx]=total/2>63 ? 63 : total/2;
        end
    end
    // Track the two moving impulses as the game really writes them. During the
    // motion test the oracle follows those writes independently of either filter.
`ifdef SNES
    localparam DOT_ROW=104;
    wire write_dot_row=ys==DOT_ROW;
    wire [2:0] written_strength=reference.mem_portA_wdata==15'h7fff ? 7 : 0;
`else
    localparam DOT_ROW=112;
    wire write_dot_row=reference.mem_portA_addr[15:8]==DOT_ROW;
    wire [23:0] written_rgb=reference.NES_PALETTE[reference.mem_portA_wdata];
    wire [5:0] intensity=int'(written_rgb[23:20])+2*int'(written_rgb[15:12])+int'(written_rgb[7:4]);
    wire [2:0] written_strength=intensity<32?0:(intensity-32)/4;
`endif
    reg [2:0] point_a=0,point_b=0;
    always @(posedge clk)if(reference.mem_portA_we && write_dot_row)begin
        if(reference.mem_portA_addr[7:0]==80)point_a<=written_strength;
        if(reference.mem_portA_addr[7:0]==100)point_b<=written_strength;
    end
    function automatic int weight_at(input int distance);
        if(distance<0)distance=-distance;
        return distance<3 ? 3-distance : 0;
    endfunction
    reg [5:0] expected_light;
    always @(posedge pclk)begin
        int xx,yy;
        xx=model.mem_portB_addr[7:0];yy=model_row;
        if(moving && xx>=77 && xx<=103 && yy>=DOT_ROW-3 && yy<=DOT_ROW+3)
            expected_light<=((int'(point_a)*weight_at(xx-80)+int'(point_b)*weight_at(xx-100))*weight_at(yy-DOT_ROW))/2;
        else expected_light<=model_row<H ? lightmap[{model_row,model.mem_portB_addr[7:0]}] : 0;
    end
    function automatic [7:0] clip(input int v);
        return v>255 ? 255 : v;
    endfunction
    assign oracle_rgb={clip(int'(model.decoded_rgb[23:16])+int'(expected_light)),
                       clip(int'(model.decoded_rgb[15:8])+int'(expected_light)-(int'(expected_light)/4)),
                       clip(int'(model.decoded_rgb[7:0])+int'(expected_light)/2)};

    int bypass=0,checked=0,protected_pixels=0,changed=0;
    bit first_visible;
    bit [3:0] motion_states=0;
    task automatic frame(input reg [31:0] word_in,input bit on,input int capture);
        int fd;
        requested=word_in;
        while(x!=0 || y!=0 || dut.crt_config_active!==word_in ||
              reference.crt_config_active!==(word_in & ~BLOOM) ||
              model.crt_config_active!==(word_in & ~BLOOM))@(negedge pclk);
        fd=0;
        if($test$plusargs("capture") && capture!=0)begin
            case(capture)
                1:fd=$fopen("off.ppm","wb");2:fd=$fopen("glow.ppm","wb");
                3:fd=$fopen("bloom.ppm","wb");4:fd=$fopen("both.ppm","wb");
            endcase
            if(!fd)$fatal(1,"cannot open capture");
            $fwrite(fd,"P6\n960 720\n255\n");
        end
        repeat(1650*750)begin
            if(dut.cx!==reference.cx || dut.cy!==reference.cy)$fatal(1,"HDMI raster changed");
            if(!on)begin
                if(dut.rgb!==reference.rgb)$fatal(1,"bypass %h at %0d,%0d",word_in,x,y);
                bypass++;
            end
            if(x>=160 && x<1120 && y<720)begin
                if(on)begin
                    if(dut.rgb!==model.rgb)$fatal(1,"Bloom %h at %0d,%0d got=%h expected=%h",word_in,x,y,dut.rgb,model.rgb);
                    checked++;
                    if(dut.rgb!==reference.rgb)changed++;
                    if(moving && y==336)begin
                        if(x==461)first_visible=dut.rgb[23:16]>200;
                        if(x==536)motion_states[{first_visible,dut.rgb[23:16]>200}]=1;
                    end
                    if(covered)begin
                        if(dut.rgb!==reference.rgb)$fatal(1,"overlay");
                        protected_pixels++;
                    end
                end
                if(fd)$fwrite(fd,"%c%c%c",dut.rgb[23:16],dut.rgb[15:8],dut.rgb[7:0]);
            end
            @(negedge pclk);
        end
        if(applied!==word_in || old_applied!==(word_in & ~BLOOM))$fatal(1,"frame ACK");
        if(fd)$fclose(fd);
    endtask
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        repeat(5*1650*750)@(negedge pclk);
        frame(RGB,0,1);frame(RGB|GLOW,0,2);frame(COMPOSITE|NTSC,0,0);
        initial_flat=0;
        frame(RGB|BLOOM,1,3);frame(RGB|GLOW|BLOOM,1,4);
        frame(COMPOSITE|NTSC|BLOOM,1,0);
        extras=1;osd_toggle=1;
        frame(32'hffdff800,1,0);frame(32'hffdff000,0,0);
        frame(BLOOM,0,0);frame(RGB,0,0);
        extras=0;osd_toggle=0;moving=1;
        frame(RGB,0,0);
        repeat(3)frame(RGB|BLOOM,1,0);
        if(!protected_pixels || !changed || !field_verified || motion_states!=4'b0111)
            $fatal(1,"missing overlay, native field or motion coverage: %b",motion_states);
        $display("PASS Bloom bypass=%0d matched=%0d changed=%0d protected=%0d",bypass,checked,changed,protected_pixels);
        $finish;
    end
    initial begin repeat(65*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule
