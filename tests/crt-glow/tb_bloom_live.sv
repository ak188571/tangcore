module bloom_field_check(input wire clk,pclk,output reg done=0);
    reg strobe=0,boundary=0;
    reg [7:0] nx=0,ny=0;
    reg [15:0] write_addr=0,read_addr=0;
    reg [23:0] color=0,base=24'h072453;
    wire [23:0] pixel;
    crt_bloom_live subject(.clk(clk),.pclk(pclk),.write_pixel(strobe),.frame_start(boundary),
        .upcoming_x(nx),.upcoming_y(ny),.write_addr(write_addr),.read_addr(read_addr),
        .native_rgb(color),.game_rgb(base),.result(pixel));
    bit [2:0] field[0:61439];
    task automatic dot(input int x,y,input reg [23:0] rgb);
        int brightness;
        @(negedge clk);nx=x;ny=y;strobe=0;
        @(negedge clk);strobe=1;write_addr={ny,nx};color=rgb;
        brightness=(int'(rgb[23:20])+2*int'(rgb[15:12])+int'(rgb[7:4]))/4;
        field[y*256+x]=brightness>8 ? brightness-8 : 0;
        @(negedge clk);strobe=0;
    endtask
    function automatic [7:0] sat(input int v);
        return v>255 ? 255 : v;
    endfunction
    task automatic probe(input int x,y);
        int total,xs,ys,red;
        reg [23:0] want;
        total=0;
        for(int dy=-2;dy<=2;dy++)for(int dx=-2;dx<=2;dx++)begin
            xs=x+dx;ys=y+dy;
            if(xs>=0 && xs<256 && ys>=0 && ys<240)
                total+=int'(field[ys*256+xs])*(3-(dx<0?-dx:dx))*(3-(dy<0?-dy:dy));
        end
        red=total/2;if(red>63)red=63;
        base=x%13==0 ? 24'hf6effb : 24'h072453;
        want={sat(int'(base[23:16])+red),sat(int'(base[15:8])+red-red/4),sat(int'(base[7:0])+red/2)};
        @(negedge pclk);read_addr=y*256+x;
        repeat(8)@(negedge pclk);
        if(pixel!==want)$fatal(1,"live Bloom (%0d,%0d) got %h expected %h",x,y,pixel,want);
    endtask
    task automatic frame_start;
        repeat(3)@(negedge pclk);boundary=1;
        @(negedge pclk);boundary=0;
        repeat(7)@(negedge pclk);
    endtask
    initial begin
        dot(255,239,24'hffffff);frame_start();
        if(pixel!==base)$fatal(1,"partial startup field appeared");
        for(int y=0;y<240;y++)for(int x=0;x<256;x++)
            dot(x,y,(x==0 || x==255 || (x+13*y)%137==0)?24'hffffff:24'h383638);
        if(pixel!==base)$fatal(1,"startup field appeared in mid-frame");
        frame_start();
        for(int y=0;y<240;y++)for(int x=0;x<256;x++)probe(x,y);
        // Change a single source dot and probe the affected neighbourhood before
        // writing any later dots or rows. Its old halo must disappear immediately.
        dot(51,113,24'hffffff);
        for(int y=110;y<=116;y++)for(int x=48;x<=54;x++)probe(x,y);
        dot(51,113,0);
        for(int y=110;y<=116;y++)for(int x=48;x<=54;x++)probe(x,y);
        done=1;
    end
endmodule
