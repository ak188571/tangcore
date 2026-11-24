`timescale 1ns/1ps
module tb_ntsc;
    reg clk=0, pclk=0, resetn=0;
`ifdef SNES
    always #23.273 clk=~clk;   // 21.484 MHz SNES master clock
    always #6.734 pclk=~pclk;  // 74.25 MHz HDMI pixel clock
`else
    always #23.264 clk=~clk;
    always #6.734 pclk=~pclk;
`endif
    reg [31:0] requested=32'h00010000;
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
    function automatic [5:0] nes_code(input integer x,y);
        if(x<32) return 16;
        if(x<96) return x[0]?48:13;
        return x[3]?6'd22:6'd18;
    endfunction
    function automatic [14:0] snes_code(input integer x,y,epoch);
        if(x<32)return {3{5'd16}};
        if(x<96)return x[0]?15'h7fff:15'd0;
        return x[3]?15'h001f:15'h7c00;
    endfunction
    reg [23:0] oracle_rgb;
    wire boot_verified;
    ntsc_boot_check boot(.clk(clk),.pclk(pclk),.finished(boot_verified));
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
    snes2hdmi #(.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) reference(`PORTS(requested & ~NTSC),.overscan_widths(widths),.crt_config_applied(old_applied));
    oracle_video #(.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) model(`PORTS(requested & ~NTSC),.overscan_widths(widths),.crt_config_applied(),.oracle_rgb(oracle_rgb));
    always @(negedge clk)if(initial_flat && resetn && dut.pause_snes_for_frame_sync!==reference.pause_snes_for_frame_sync)
        $fatal(1,"flat-mode SNES pause timing changed");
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
    nes2hdmi #(.NTSC_COMPOSITE(1),.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) reference(`PORTS(requested & ~NTSC),.overscan_widths(widths),.crt_config_applied(old_applied));
    oracle_video #(.CONVERGENCE(1),.CURVATURE(1),.GLOW(1),.OVERSCAN(1)) model(`PORTS(requested & ~NTSC),.overscan_widths(widths),.crt_config_applied(),.oracle_rgb(oracle_rgb));
`endif

    `undef PORTS
    reg [10:0] x,y;
`ifdef SNES
    iosys_bl616 #(.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1),.SUPPORT_CRT(1),.SUPPORT_ROMXFR(1)) capabilities();
`else
    iosys_bl616 #(.SUPPORT_NTSC(1),.SUPPORT_CONVERGENCE(1),.SUPPORT_CURVE(1),.SUPPORT_GLOW(1)) capabilities();
`endif
    initial if(capabilities.CONF_STR[127:0]!=";CRTCON1;CRTNTC1")$fatal(1,"missing core capability");
    reg covered;
    always @(posedge pclk)begin
        x<=dut.cx;y<=dut.cy;
`ifdef SNES
        covered<=dut.osd_pixel || dut.load_pixel;
`else
        covered<=dut.osd_pixel;
`endif
    end

    function automatic int signal_sample(input reg [23:0] color_in,input int p);
        int r,g,b,y,u,v;
        r=color_in[23:16];g=color_in[15:8];b=color_in[7:0];
        y=(r+2*g+b)/4;u=b-y;v=r-y;
        case(p)
            0:return y+(v>>>1);
            1:return y-(v>>>2)+(u>>>1);
            default:return y-(v>>>2)-(u>>>1);
        endcase
    endfunction
    function automatic [7:0] clipped(input int v);
        return v<0 ? 0 : v>255 ? 255 : v;
    endfunction
    // Reference the three carrier samples explicitly, independent of the RTL
    // phase counters, decoder tap selection and registered arithmetic.
    function automatic [23:0] demod(input reg [23:0] l,c,input int phase);
        int d[3];reg [23:0] q;
        for(int k=0;k<3;k++) d[k]=signal_sample(k==phase?l:c,k)-signal_sample(c,k);
        q[23:16]=clipped(int'(c[23:16])+((5*d[0]-d[1]-d[2])>>>3));
        q[15:8]=clipped(int'(c[15:8])+((-2*d[0]+d[1]+7*d[2])>>>4));
        q[7:0]=clipped(int'(c[7:0])+((d[0]+4*d[1]-2*d[2])>>>3));
        return (q & 24'hf8f8f8)==(c & 24'hf8f8f8) ? c : (q & 24'hf8f8f8);
    endfunction
    reg [23:0] decoded[65536], previous_input=0, delayed[3];
    reg [15:0] addresses[3];reg [2:0] valid=0;
    int epoch=-1;
    always @(posedge clk)begin
        int native_x,native_y;reg [23:0] code;
        valid<={valid[1:0],reference.mem_portA_we};
        if(reference.mem_portA_we)begin
            native_x=reference.mem_portA_addr[7:0];
`ifdef SNES
            native_y=ys;
            code={reference.mem_portA_wdata[4:0],3'b0,reference.mem_portA_wdata[9:5],3'b0,reference.mem_portA_wdata[14:10],3'b0};
`else
            native_y=reference.mem_portA_addr[15:8];code=reference.NES_PALETTE[reference.mem_portA_wdata];
`endif
            if(native_x==0 && native_y==0)epoch++;
            delayed[0]<=demod(native_x==0?code:previous_input,code,(2*native_x+native_y+epoch)%3);
            addresses[0]<=reference.mem_portA_addr;previous_input<=code;
        end
        for(int k=1;k<3;k++)begin delayed[k]<=delayed[k-1];addresses[k]<=addresses[k-1];end
        if(valid[2])decoded[addresses[2]]<=delayed[2];
    end
    always @(posedge pclk) oracle_rgb<=decoded[model.mem_portB_addr];

    reg [23:0] last_frame[960*720];
    int flat_checked=0,false_color=0,crawl=0,checked=0,bypass=0,protected_pixels=0;
    task automatic frame(input reg [31:0] word_in,input bit on,input int capture);
        int fd,idx;
        requested=word_in;
        while(x!=0 || y!=0 || dut.crt_config_active!==word_in ||
              reference.crt_config_active!==(word_in & ~NTSC))@(negedge pclk);
        fd=0;
        if($test$plusargs("capture") && capture!=0)begin
            case(capture)
                1:fd=$fopen("composite.ppm","wb");2:fd=$fopen("ntsc-a.ppm","wb");3:fd=$fopen("ntsc-b.ppm","wb");
            endcase
            if(!fd)$fatal(1,"cannot open capture");$fwrite(fd,"P6\n960 720\n255\n");
        end
        repeat(1650*750)begin
            if(dut.cx!==reference.cx || dut.cy!==reference.cy)$fatal(1,"HDMI raster moved");
            if(!on)begin
                if(dut.rgb!==reference.rgb)$fatal(1,"bypass %h at %0d,%0d",word_in,x,y);
                bypass++;
            end
            if(x>=160 && x<1120 && y<720)begin
                idx=y*960+x-160;
                if(on)begin
                    if(dut.rgb!==model.rgb)$fatal(1,"NTSC %h at %0d,%0d got=%h expected=%h",word_in,x,y,dut.rgb,model.rgb);
                    checked++;
                    if(covered)begin
                        if(dut.rgb!==reference.rgb)$fatal(1,"overlay");
                        protected_pixels++;
                    end
                    if(capture==2 || capture==3)begin
                        if(x>=180 && x<260)begin
                            if(dut.rgb!==reference.rgb)$fatal(1,"flat field");
                            flat_checked++;
                        end
                        if(x>=550 && x<1080 && (x-160)%30==20 && dut.rgb!==reference.rgb)
                            $fatal(1,"constant saturated color changed");
                        if(x>=308 && x<500 && (dut.rgb[23:16]!=dut.rgb[15:8] || dut.rgb[7:0]!=dut.rgb[15:8]))false_color++;
                        if(capture==3 && x>=550 && x<1080 && dut.rgb!==last_frame[idx])crawl++;
                        last_frame[idx]=dut.rgb;
                    end
                end
                if(fd)$fwrite(fd,"%c%c%c",dut.rgb[23:16],dut.rgb[15:8],dut.rgb[7:0]);
            end
            @(negedge pclk);
        end
        if(applied!==word_in || old_applied!==(word_in & ~NTSC))$fatal(1,"frame acknowledgment");
        if(fd)$fclose(fd);
    endtask
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        repeat(5*1650*750)@(negedge pclk);
        frame(RGB,0,0);frame(COMPOSITE,0,1);
        frame(COMPOSITE|NTSC,1,2);frame(COMPOSITE|NTSC,1,3);
        if(!crawl || !false_color || !flat_checked)$fatal(1,"missing temporal or spatial coverage");
        extras=1;osd_toggle=1;initial_flat=0;
        frame(32'hffdff000,1,0); // previous effects, crop, curve and convergence
        frame(32'hffdfe000,0,0);
        frame(NTSC,0,0);frame(RGB,0,0);
        if(!protected_pixels || !boot_verified)$fatal(1,"missing overlay or startup coverage");
        $display("PASS NTSC bypass=%0d matched=%0d flat=%0d false_color=%0d temporal_edge=%0d protected=%0d",bypass,checked,flat_checked,false_color,crawl,protected_pixels);
        $finish;
    end
    initial begin repeat(55*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule

// Start in the middle of a raster, like a core still drawing its boot image.
// A valid correction can reach RAM before it is safe to display that RAM.
module ntsc_boot_check(input wire clk,pclk,output reg finished=0);
    reg write_pixel=0,first_row=0,frame_start=0;
    reg [8:0] addr=0;
    reg [23:0] color=0;
    localparam RAW=24'h303030;
    wire [23:0] result;
    crt_ntsc_composite #(.ADDR_WIDTH(9),.DEPTH(512)) decoder(
        .clk(clk),.pclk(pclk),.write_pixel(write_pixel),.first_row(first_row),
        .enable(1'b1),.frame_start(frame_start),.write_addr(addr),.read_addr(9'd511),
        .native_rgb(color),.raw_rgb(RAW),.pixel(result));

    task automatic source_dot(input int pos);
        @(negedge clk);
        write_pixel=1;addr=pos;first_row=pos<256;color=pos[0]?24'hf8f8f8:0;
    endtask
    task automatic flush_writes;
        @(negedge clk);write_pixel=0;
        repeat(8)@(negedge clk);
    endtask
    task automatic boundary;
        @(negedge pclk);frame_start=1;
        @(negedge pclk);frame_start=0;
    endtask
    initial begin
        for(int i=256;i<512;i++)source_dot(i);
        flush_writes();boundary();
        if(result!==RAW)$fatal(1,"partly written cache replaced the boot image");
        for(int i=0;i<512;i++)source_dot(i);
        flush_writes();
        if(result!==RAW)$fatal(1,"NTSC cache became visible in mid-frame");
        boundary();
        if(result===RAW || $isunknown(result))$fatal(1,"NTSC cache did not become visible");
        finished=1;
    end
endmodule
