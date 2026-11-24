`timescale 1ns/1ps
module tb_glow;
    reg clk=0, pclk=0, resetn=0;
    always #23 clk=~clk;
    always #5 pclk=~pclk;
    wire [31:0] requested;
    wire [31:0] applied, old_applied;
    reg osd_toggle=0;
    reg running=1; reg extras=0;
    // Repeating light/color bands give both implementations identical game input.
`ifdef SNES
    reg dotclk=0;
    reg [8:0] xs=0,ys=0;
    always @(posedge clk) if(running) begin
        dotclk<=~dotclk;
        if(dotclk) begin
            xs<=xs+1'b1;
            if(xs==511) ys<=ys+1'b1;
        end
    end
    wire [14:0] color = (xs[5:1]==0 && ys[3]) ? 15'h7fff : xs[8:7]==3 ? (xs[5] ? 15'h6b5a : 15'h0000) :
                        (xs[5]^ys[3]) ? 15'b00101_00110_11011 : 15'b11101_00110_00011;
    `define PORTS .clk(clk),.resetn(resetn),.dotclk(dotclk),.hblank(xs>509),.vblank(ys[7:0]>239),.rgb5(color),.xs(xs),.ys(ys),.core_config(requested),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.audio_l(16'h1234),.audio_r(16'h5678),.audio_ready(dotclk),.snes_refresh(1'b1),.clk_pixel(pclk),.clk_5x_pixel(pclk),.locked(1'b1),.load_status(extras ? 5'd7 : 5'd0)
    snes2hdmi #(.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) dut(`PORTS,.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) prior(`PORTS,.overscan_widths(widths),.crt_config_applied(old_applied));
    wire load_cover=prior.load_pixel;
`else
    reg [8:0] cycle=0,scanline=0;
    always @(posedge clk) if(running) begin
        if(cycle==340) begin
            cycle<=0;
            scanline<=scanline==261?0:scanline+1'b1;
        end else cycle<=cycle+1'b1;
    end
    wire [5:0] color=(cycle[4:0]==0 && scanline[3]) ? 6'd48 : cycle[7:6]==3 ? (cycle[4] ? 6'd0 : 6'd13) :
                     (cycle[4]^scanline[3]) ? 6'd22 : 6'd18;
    `define PORTS .clk(clk),.resetn(resetn),.color(color),.cycle(cycle),.scanline(scanline),.sample(16'h1234),.aspect_8x7(1'b0),.core_config(requested),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.clk_pixel(pclk),.clk_5x_pixel(pclk)
    nes2hdmi #(.GLOW(1),.OVERSCAN(1)) dut(`PORTS,.overscan_widths(widths),.crt_config_applied(applied));
    prior_video #(.OVERSCAN(1)) prior(`PORTS,.overscan_widths(widths),.crt_config_applied(old_applied));
    wire load_cover=0;
`endif
    `undef PORTS
    reg [10:0] x;
    reg [9:0] y;
    reg [31:0] cfg;
    reg osd, loading;
    always @(posedge pclk) begin
        x<=prior.cx; y<=prior.cy; cfg<=prior.crt_config_active;
        osd<=prior.osd_pixel; loading<=load_cover;
    end
    reg rx=1;
    wire [31:0] widths;
`ifdef SNES
    iosys_bl616 #(.SUPPORT_GLOW(1),.FREQ(21_484_000),.SUPPORT_CRT(1),.SUPPORT_ROMXFR(1)) control(
        .transport_hold(1'b0),.load_row(1'b0),.load_char(8'd0),
`else
    iosys_bl616 #(.SUPPORT_GLOW(1),.FREQ(21_492_000)) control(
`endif
        .clk(clk),.hclk(pclk),.resetn(resetn),.uart_rx(rx),.uart_tx(),
        .core_config(requested),.overscan_widths(widths),.crt_config_applied(applied),
        .joy1(12'd0),.joy2(12'd0),.osd_visible(1'b0),.overlay_x(8'd0),.overlay_y(8'd0),
        .mgmt_readdata(16'd0),.fdd_request(2'd0));
    initial begin
        if (control.CONF_STR[55:0] != "CRTGLO1") $fatal(1,"Glow capability missing");
    end
    task automatic send_byte(input byte b);
        @(negedge clk); rx=0; #500;
        for(integer i=0;i<8;i++) begin rx=b[i]; #500; end
        rx=1; #1000;
    endtask
    task automatic header(input byte len,op);
        send_byte(8'haa); send_byte(0); send_byte(len); send_byte(op);
    endtask
    task automatic write_word(input byte op,input bit [31:0] value);
        reg [31:0] prev;
        prev=widths;
        header(5,op);
        send_byte(value[31:24]); send_byte(value[23:16]); send_byte(value[15:8]);
        if(widths!==prev) $fatal(1,"partial width word");
        send_byte(value[7:0]);
        repeat(12) @(negedge clk);
        if(op==8'h14 && widths!==value || op==3 && requested!==value)
            $fatal(1,"UART op=%h value=%h read cfg=%h widths=%h",op,value,requested,widths);
    endtask


    reg [23:0] before_glow[960], after_glow[960], screen[960];
    reg protected_pixel[960];
    integer checked_off=0, checked_on=0, raised=0, dark_unchanged=0;
    integer left_only=0, right_only=0, overlay_count=0, saturated=0;
    integer frame=0;
    function automatic int emission(input integer x);
        int y;
        if(x<0 || x>=960) return 0;
        y=int'(before_glow[x][23:19])+2*int'(before_glow[x][15:11])+int'(before_glow[x][7:3]);
        return y>96 ? y-96 : 0;
    endfunction
    function automatic int maximum(input int a,b); return a>b?a:b; endfunction
    always @(posedge pclk) begin
        if(prior.cx>=160 && prior.cx<1120 && prior.cy<720)begin
            before_glow[prior.cx-160]=prior.game_rgb_display;
            after_glow[prior.cx-160]=dut.game_rgb_display;
            protected_pixel[prior.cx-160]=prior.osd_pixel || load_cover;
        end
    end
    always @(negedge pclk) if(resetn)begin
        if(x==0 && y==0)frame++;
        if(frame>=2)begin
            if(dut.cx!==prior.cx || dut.cy!==prior.cy || applied!==old_applied)
                $fatal(1,"coordinates or ACK");
            if(cfg!=dut.crt_config_active && (x!=0 || y!=0))$fatal(1,"midframe update");
            if(!(cfg[15] && cfg[16])) begin
                if(dut.rgb!==prior.rgb)$fatal(1,"OFF RGB x=%0d y=%0d cfg=%h",x,y,cfg);
                checked_off++;
            end else begin
                if(x<160 || x>=1120 || y>=720 || osd || loading)begin
                    if(dut.rgb!==prior.rgb)$fatal(1,"border or OSD changed");
                    if(osd || loading) overlay_count++;
                end
                if(x>=160 && x<1120 && y<720)screen[x-160]=dut.rgb;
                if(x==1121 && y<720) for(integer i=0;i<960;i++)begin
                    int l,r,gain,value;
                    reg [23:0] want;
                    l=maximum(emission(i-1),emission(i-2)/2);
                    r=maximum(emission(i+1),emission(i+2)/2);
                    gain=maximum(l,r);
                    for(integer ch=0;ch<3;ch++)begin
                        value=int'(before_glow[i][8*ch+:8])+gain;
                        want[8*ch+:8]=value>255?255:value;
                        saturated+=(value>255);
                    end
                    if(after_glow[i]!==want)$fatal(1,"ON x=%d y=%d cfg=%h before=%h actual=%h want=%h",i,y,cfg,before_glow[i],after_glow[i],want);
                    if((cfg & 32'h7fc00000)==0 && !protected_pixel[i] && screen[i]!==want)
                        $fatal(1,"HDMI RGB");
                    checked_on++;
                    raised+=(want!=before_glow[i]);dark_unchanged+=(gain==0);
                    left_only+=(l && !r);right_only+=(r && !l);
                end
            end
        end
    end
    reg [7:0] probe_pixel=0;
    reg probe_valid=0;
    wire [23:0] probe_result;
    crt_short_glow probe(.pclk(pclk),.valid(probe_valid),.pixel({3{probe_pixel}}),.result(probe_result));
    initial begin
        integer xout, expected;
        @(negedge pclk);
        for(integer n=0;n<40;n++)begin
            probe_valid=n>=4 && n<=31;
            probe_pixel=(n==3 || n==12 || n==32)?255:(n==23)?192:32;
            @(negedge pclk);
            xout=n-5;
            if(xout>=4 && xout<=31)begin
                case(xout)
                    12: expected=255;
                    11,13: expected=60;
                    10,14: expected=46;
                    23: expected=192;
                    default: expected=32;
                endcase
                if(probe_result!={3{expected[7:0]}})$fatal(1,"isolated highlight, x=%d expected=%d rgb=%h",xout,expected,probe_result);
            end
        end
        $display("PASS isolated white on gray: 32 46 60 255 60 46 32; midgray 192 emits zero; both borders clipped");
    end
    initial begin
        repeat(10) @(negedge clk);resetn=1;osd_toggle=1;
        wait(frame==3);
        for(integer slot=0;slot<10;slot++)begin
            reg [31:0] value;
            do @(negedge pclk);while(x!=510||y!=101);
            case(slot)
                0:value=32'h00010000; // live baseline
                1:value=32'hffff0000; // live baseline, all config fields set
                2:begin running=0;value=32'h00008000;end // Glow requested, CRT OFF
                3:value=32'h00018000;
                4:value=32'h80018000; // chroma bleed then Glow
                5:begin extras=1;write_word(8'h14,32'h08102018);value=32'h55e58000;end
                6:value=32'hdaab8000;
                7:value=32'h55e50000;
                8:value=32'hdaab0000;
                default:value=0;
            endcase
            write_word(3,value);
            wait(applied==value);
        end
        if(!raised || !dark_unchanged || !left_only || !right_only || !overlay_count || !saturated)
            $fatal(1,"coverage %d %d %d %d %d %d",raised,dark_unchanged,left_only,right_only,overlay_count,saturated);
        $display("PASS OFF=%0d ON=%0d raised=%0d zero_lift=%0d left=%0d right=%0d overlay=%0d clipped_channels=%0d",checked_off,checked_on,raised,dark_unchanged,left_only,right_only,overlay_count,saturated);
        $finish;
    end
    initial begin repeat(25*1237500) @(negedge pclk);$fatal(1,"timeout");end
endmodule
