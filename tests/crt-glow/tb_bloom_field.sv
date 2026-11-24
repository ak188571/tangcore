// Exercise the actual RAM ports with successive independent images. The
// smaller height keeps a full-frame sweep, including all four borders, cheap.
module bloom_field_check(input wire clk,pclk,output reg done=0);
    localparam WIDTH=256, HEIGHT=8;
    reg strobe=0,boundary=0;
    reg [7:0] x=0,y=0;
    reg [10:0] read_addr=0;
    reg [23:0] source=0,base=24'h072453;
    wire [23:0] pixel;
    crt_bloom #(.HEIGHT(HEIGHT),.ADDR_WIDTH(11),.DEPTH(WIDTH*HEIGHT)) subject(
        .clk(clk),.pclk(pclk),.write_pixel(strobe),.source_x(x),.source_y(y),
        .native_rgb(source),.game_rgb(base),.read_addr(read_addr),.frame_start(boundary),.result(pixel));
    function automatic [23:0] stimulus(input int xx,yy,frame);
        if(frame==2)return 24'h313e41; // the same bright spots disappear
        if(xx==0 || xx==255 || xx==11*yy+frame*17)return 24'hffffff;
        if((xx+yy*7+frame*11)%19==2)return 24'hffe060;
        return 24'h372043;
    endfunction
    function automatic int contribution(input int xx,yy,f);
        int a;reg [23:0] v;
        if(xx<0 || xx>=WIDTH || yy<0 || yy>=HEIGHT)return 0;
        v=stimulus(xx,yy,f);a=(int'(v[23:20])+2*int'(v[15:12])+int'(v[7:4]))/4;
        return a>8 ? a-8 : 0;
    endfunction
    function automatic [7:0] sat(input int v);
        return v>255 ? 255 : v;
    endfunction
    task automatic write_rows(input int first,f);
        for(int yy=first;yy<HEIGHT;yy++)begin
            for(int xx=0;xx<WIDTH;xx++)begin
                @(negedge clk);strobe=1;x=xx;y=yy;source=stimulus(xx,yy,f);
                @(negedge clk);strobe=0;
            end
            repeat(5)@(negedge clk);
        end
        repeat(530)@(negedge clk);
    endtask
    task automatic next_frame;
        @(negedge pclk);boundary=1;
        @(negedge pclk);boundary=0;
        repeat(3)@(negedge pclk);
    endtask
    initial begin
        int total,er,eg,eb;
        reg [23:0] want;
        write_rows(2,0);next_frame();
        if(pixel!==base)$fatal(1,"partially written Bloom memory reached output");
        for(int f=0;f<3;f++)begin
            write_rows(0,f);
            if(f==0 && pixel!==base)$fatal(1,"Bloom became visible during a frame");
            next_frame();
            for(int yy=0;yy<HEIGHT;yy++)for(int xx=0;xx<WIDTH;xx++)begin
                total=0;
                for(int dy=-2;dy<=2;dy++)for(int dx=-2;dx<=2;dx++)
                    total+=contribution(xx+dx,yy+dy,f)*(3-(dx<0?-dx:dx))*(3-(dy<0?-dy:dy));
                er=total/2;if(er>63)er=63;
                eg=er-er/4;eb=er/2;
                base=xx%5==0 ? 24'hfaeffb : 24'h072453;
                want={sat(int'(base[23:16])+er),sat(int'(base[15:8])+eg),sat(int'(base[7:0])+eb)};
                read_addr=yy*WIDTH+xx;
                repeat(2)@(negedge pclk);
                if(pixel!==want)$fatal(1,"field frame=%0d (%0d,%0d) %h expected %h",f,xx,yy,pixel,want);
            end
        end
        done=1;
    end
endmodule
