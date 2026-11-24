`timescale 1ns/1ps
module tb_signal;
    reg clk=0, pclk=0, resetn=0;
    always #23 clk=~clk;
    always #5 pclk=~pclk;
    reg [31:0] requested=32'h00010000;
    localparam RGB=32'h00010000, COMPOSITE=32'h80030000;
    wire [31:0] widths=0;
    wire [31:0] applied, old_applied;
    reg osd_toggle=0;
    reg extras=0;
    // Stationary vertical color bars isolate the horizontal transfer function.
`ifdef SNES
    reg dotclk=0;
    reg [8:0] xs=0,ys=0;
    always @(posedge clk) begin
        dotclk<=~dotclk;
        if(dotclk) begin
            xs<=xs+1'b1;
            if(xs==511) ys<=ys+1'b1;
        end
    end
    wire [14:0] color=xs[6] ? 15'h001f : 15'h7c00;
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.dotclk(dotclk),.hblank(xs>509),.vblank(ys[7:0]>239),.rgb5(color),.xs(xs),.ys(ys),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.audio_l(16'h1234),.audio_r(16'h5678),.audio_ready(dotclk),.snes_refresh(1'b1),.clk_pixel(pclk),.clk_5x_pixel(pclk),.locked(1'b1),.load_status(extras ? 5'd7 : 5'd0)
    snes2hdmi #(.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    snes2hdmi #(.GLOW(1),.OVERSCAN(1),.LOAD_STATUS(1),.CRT_STAGE1(1),.CRT_BLUR(1),.CRT_SCAN(1)) reference(`PORTS(RGB),.overscan_widths(widths),.crt_config_applied(old_applied));
`else
    reg [8:0] cycle=0,scanline=0;
    always @(posedge clk) begin
        if(cycle==340) begin
            cycle<=0;
            scanline<=scanline==261?0:scanline+1'b1;
        end else cycle<=cycle+1'b1;
    end
    wire [5:0] color=cycle[5] ? 6'd22 : 6'd18;
    `define PORTS(config_word) .clk(clk),.resetn(resetn),.color(color),.cycle(cycle),.scanline(scanline),.sample(16'h1234),.aspect_8x7(1'b0),.core_config(config_word),.overlay(extras),.osd_window(32'h01011010),.osd_window_toggle(osd_toggle),.overlay_color(15'h4a53),.clk_pixel(pclk),.clk_5x_pixel(pclk)
    nes2hdmi #(.GLOW(1),.OVERSCAN(1)) dut(`PORTS(requested),.overscan_widths(widths),.crt_config_applied(applied));
    nes2hdmi #(.GLOW(1),.OVERSCAN(1)) reference(`PORTS(RGB),.overscan_widths(widths),.crt_config_applied(old_applied));
`endif

    `undef PORTS
    reg [10:0] x,y;
    reg covered;
    always @(posedge pclk)begin
        x<=dut.cx;y<=dut.cy;
`ifdef SNES
        covered<=reference.osd_pixel || reference.load_pixel;
`else
        covered<=reference.osd_pixel;
`endif
    end
    reg [23:0] raw[960],output_row[960];
    integer equal_clocks=0,edges=0,flat=0,mode_pixels=0;
    function automatic integer weak_blur(input integer n,ch);
        integer l,c,r;
        l=raw[n==0?0:n-1][8*ch+:8];c=raw[n][8*ch+:8];r=raw[n==959?959:n+1][8*ch+:8];
        return (l+14*c+r+8)/16;
    endfunction
    function automatic integer luma(input integer n);
        return (weak_blur(n,2)+2*weak_blur(n,1)+weak_blur(n,0)+2)/4;
    endfunction
    function automatic integer smooth(input integer c,p,q);
        return (2*c+p+q+2)/4;
    endfunction
    task automatic check_line;
        integer p,q,change_luma,value;
        reg [23:0] expected;
        for(integer n=0;n<960;n++)begin
            p=n>0?n-1:0;q=n>1?n-2:0;
            change_luma=luma(n)-smooth(luma(n),luma(p),luma(q));
            for(integer ch=0;ch<3;ch++)begin
                value=smooth(weak_blur(n,ch),weak_blur(p,ch),weak_blur(q,ch))+change_luma;
                expected[8*ch+:8]=(value<0)?0:((value>255)?255:value);
            end
            if(output_row[n]!==expected)
                $fatal(1,"Composite x=%0d y=%0d raw=%h got=%h expected=%h",n,y,raw[n],output_row[n],expected);
            if(output_row[n]!=raw[n])edges++;else flat++;
            if(y==360 && n>1 && n<958 && raw[n]!=raw[n-1] && n<250)
                $display("EDGE x=%0d raw=%h/%h composite=%h %h %h %h",n,raw[n-1],raw[n],
                          output_row[n-1],output_row[n],output_row[n+1],output_row[n+2]);
        end
        mode_pixels+=960;
    endtask
    task automatic check_frame(input reg [31:0] config_word,input bit composite);
        requested=config_word;
        wait(applied==config_word);
        do @(negedge pclk);while(x!=0 || y!=0);
        repeat(1650*750)begin
            if(dut.cx!==reference.cx || dut.cy!==reference.cy)$fatal(1,"geometry changed");
            if(composite && y<720 && x>=160 && x<1120)begin
                raw[x-160]=reference.rgb;output_row[x-160]=dut.rgb;
                if(x==1119)check_line();
            end else if(!composite || y<720)begin
                // During vertical blank HDMI emits control/data islands, not RGB.
                if(dut.rgb!==reference.rgb)$fatal(1,"RGB or border mismatch at %d,%d",x,y);
                equal_clocks++;
            end
            @(negedge pclk);
        end
    endtask
    integer protected_pixels=0,visible_changes=0;
    task automatic check_overlay;
        extras=1;osd_toggle=1;requested=COMPOSITE;
        wait(applied==COMPOSITE);
        do @(negedge pclk);while(x!=0 || y!=0);
        repeat(1650*750)begin
            if(y<720 && x>=160 && x<1120)begin
                if(covered)begin
                    if(dut.rgb!==reference.rgb)$fatal(1,"overlay color mismatch");
                    protected_pixels++;
                end else if(dut.rgb!=reference.rgb)visible_changes++;
            end
            @(negedge pclk);
        end
        if(!protected_pixels || !visible_changes)$fatal(1,"overlay coverage");
        $display("PASS protected OSD/load pixels=%0d visible changes=%0d",protected_pixels,visible_changes);
    endtask
    initial begin
        repeat(12)@(negedge clk);resetn=1;
        repeat(3*1650*750)@(negedge pclk);
        check_frame(RGB,0);check_frame(COMPOSITE,1);check_frame(COMPOSITE & ~RGB,0);check_frame(RGB,0);
        if(edges==0 || flat==0 || mode_pixels!=960*720)$fatal(1,"insufficient coverage");
        $display("PASS signal profiles equal_clocks=%0d composite_pixels=%0d edge_changed=%0d unchanged=%0d",equal_clocks,mode_pixels,edges,flat);
        check_overlay();
        $finish;
    end
    initial begin repeat(22*1650*750)@(negedge pclk);$fatal(1,"timeout");end
endmodule
