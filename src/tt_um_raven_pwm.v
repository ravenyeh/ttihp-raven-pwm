// 8 位元互補 PWM 控制器 + RGB 調光，Tiny Tapeout 介面
// 重做 0.35 um 論文題目：這版只用標準數位邏輯，並多留觀測腳方便量測。
//
// SPI mode 0，一次 16 bit，高位先送：{寫入=1, 位址[6:0], 資料[7:0]}，SCLK <= clk/8
//   0 DUTY  占空比   1 TOP  週期 = TOP+1 個 clk
//   2 DEAD  死區 = DEAD+1 個 clk   3 CTRL  bit0 啟動、bit1 解除鎖定（自動歸零）
//   4 R  5 G  6 B  亮度 0-255（已做亮度曲線修正）
//   7 LED  bit0 開、bit1 呼吸、bit2 反相（共陽 LED）   8 RATE  漸變速度，越大越慢
// LED 週期 4224 clk（50 MHz 時 11.8 kHz）。通電預設為呼吸，不需任何指令。
`default_nettype none
module tt_um_raven_pwm (
    input  wire [7:0] ui_in,   // 0 SCLK, 1 MOSI, 2 CS_N, 3 FAULT_N（低電位＝立刻關閉）
    output wire [7:0] uo_out,  // 0 PWM_H, 1 PWM_L, 2 LOCKED, 3 SYNC, 4 RAW, 5 MISO, 6 clk/2, 7 RUN
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out, // 0 LED_R, 1 LED_G, 2 LED_B, 3 LED_SYNC, 7:4 計數器低 4 位元
    output wire [7:0] uio_oe,
    input  wire       ena, clk, rst_n
);
    wire fault_n = ui_in[3];

    // 外部訊號同步
    reg [2:0] sck; reg [1:0] mosi, cs, flt;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin sck <= 0; mosi <= 0; cs <= 2'b11; flt <= 0; end
        else begin
            sck <= {sck[1:0], ui_in[0]}; mosi <= {mosi[0], ui_in[1]};
            cs <= {cs[0], ui_in[2]};     flt  <= {flt[0], fault_n};
        end
    wire rise = sck[1] & ~sck[2], fall = ~sck[1] & sck[2];

    // SPI 與暫存器
    reg [3:0] n; reg [14:0] sh; reg [7:0] tx, duty, top, dead; reg run, arm, armed;
    reg [7:0] cr, cg, cb, rate; reg [2:0] lctl;
    wire [15:0] w = {sh, mosi[1]};
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            n <= 0; sh <= 0; tx <= 0; duty <= 0; top <= 8'd255; dead <= 8'd4; run <= 0; arm <= 0;
            cr <= 8'd64; cg <= 8'd64; cb <= 8'd64; rate <= 8'd47; lctl <= 3'b011;
        end else begin
            arm <= 0;
            if (cs[1]) n <= 0;
            else begin
                if (rise) begin
                    n <= n + 1'b1; sh <= w[14:0];
                    if (n == 4'd15 && w[15]) case (w[14:8])
                        7'd0: duty <= w[7:0];
                        7'd1: top  <= w[7:0];
                        7'd2: dead <= w[7:0];
                        7'd3: begin run <= w[0]; arm <= w[1]; end
                        7'd4: cr <= w[7:0];
                        7'd5: cg <= w[7:0];
                        7'd6: cb <= w[7:0];
                        7'd7: lctl <= w[2:0];
                        7'd8: rate <= w[7:0];
                        default: ;
                    endcase
                end
                if (fall) begin
                    if (n == 4'd8) case (sh[6:0])
                        7'd0: tx <= duty;
                        7'd1: tx <= top;
                        7'd2: tx <= dead;
                        7'd3: tx <= {6'd0, armed, run};
                        7'd4: tx <= cr;
                        7'd5: tx <= cg;
                        7'd6: tx <= cb;
                        7'd7: tx <= {5'd0, lctl};
                        7'd8: tx <= rate;
                        default: tx <= 8'hA5;   // 讀不存在的位址會回 A5，用來確認晶片活著
                    endcase
                    else tx <= {tx[6:0], 1'b0};
                end
            end
        end

    // 保護：FAULT_N 不經時脈直接鎖住，要重新解除才會輸出。開機預設鎖定。
    wire arst_n = rst_n & fault_n;
    always @(posedge clk or negedge arst_n)
        if (!arst_n) armed <= 0;
        else if (arm & flt[1]) armed <= 1;
    wire go = run & armed & ena;

    // 計數器；新設定只在週期交界生效，中途改值不會出現殘缺脈波
    reg [7:0] cnt, duty_s, top_s, dead_s;
    wire last = cnt >= top_s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin cnt <= 0; duty_s <= 0; top_s <= 8'd255; dead_s <= 8'd4; end
        else if (!go || last) begin cnt <= 0; duty_s <= duty; top_s <= top; dead_s <= dead; end
        else cnt <= cnt + 1'b1;

    // 互補輸出與死區
    reg raw, h, l; reg [7:0] d;
    wire nxt = cnt < duty_s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin raw <= 0; h <= 0; l <= 0; d <= 8'd4; end
        else if (!go) begin raw <= 0; h <= 0; l <= 0; d <= dead; end
        else begin
            raw <= nxt;
            if (nxt != raw)  begin h <= 0; l <= 0; d <= dead_s; end
            else if (d != 0) begin h <= 0; l <= 0; d <= d - 1'b1; end
            else             begin h <= nxt; l <= ~nxt; end
        end

    // ---- RGB 調光 ----
    // g 從 0 數到 255，越大停越久（g/8+1 個 clk），LED 在 g < 亮度時亮。
    // 亮的時間因此接近亮度平方，人眼看起來均勻，也不用乘法或查表。
    reg [7:0] g; reg [4:0] gd;
    wire gn = gd == g[7:3], lend = gn & (g == 8'd255);
    reg [7:0] env, rc; reg up;           // 漸變包絡：0 全暗，255 全亮
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin g <= 0; gd <= 0; env <= 0; rc <= 0; up <= 1; end
        else begin
            gd <= gn ? 5'd0 : gd + 1'b1;
            if (gn) g <= g + 1'b1;
            if (lend) begin
                rc <= rc == 0 ? rate : rc - 1'b1;
                if (rc == 0) begin
                    if (!lctl[0] || (lctl[1] && !up)) begin if (env != 0) env <= env - 1'b1; end
                    else if (env != 8'd255) env <= env + 1'b1;
                    if (lctl[1:0] != 2'b11) up <= 1;
                    else if (up ? env == 8'd254 : env == 8'd1) up <= ~up;
                    else if (env == 8'd255) up <= 0;
                    else if (env == 0) up <= 1;
                end
            end
        end

    // g = 255 的 32 個 clk 內 LED 必定全暗，趁這時用一個移位乘法器依序算出
    // 三色的實際亮度 = 顏色 * 包絡（27 個 clk），所以換值不會閃
    reg [1:0] ch; reg [3:0] k; reg [7:0] acc; reg st; reg [7:0] lr, lg, lb;
    wire [7:0] ca = ch == 0 ? cr : ch == 2'd1 ? cg : cb;
    wire [8:0] sum = {1'b0, acc} + (env[k[2:0]] ? {1'b0, ca} : 9'd0);
    wire [7:0] lv = acc + {7'd0, st};                 // st：捨去的位元有值就進位
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin ch <= 0; k <= 0; acc <= 0; st <= 0; lr <= 0; lg <= 0; lb <= 0; end
        else if (g != 8'd255) begin ch <= 0; k <= 0; acc <= 0; st <= 0; end
        else if (ch != 2'd3) begin
            if (!k[3]) begin acc <= sum[8:1]; st <= st | sum[0]; k <= k + 1'b1; end
            else begin
                case (ch) 2'd0: lr <= lv; 2'd1: lg <= lv; default: lb <= lv; endcase
                acc <= 0; st <= 0; k <= 0; ch <= ch + 1'b1;
            end
        end
    reg [2:0] led; reg lsync;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin led <= 0; lsync <= 0; end
        else begin led <= {g < lb, g < lg, g < lr} ^ {3{lctl[2]}}; lsync <= lend; end

    // SYNC 先過正反器再輸出：直接解碼 cnt == 0 會在計數器進位時冒出毛刺
    reg sync;
    always @(posedge clk or negedge rst_n) if (!rst_n) sync <= 0; else sync <= go & last;

    reg half;
    always @(posedge clk or negedge rst_n) if (!rst_n) half <= 0; else half <= ~half;

    assign uo_out  = {go, half, tx[7], raw, sync, ~armed, l & armed & fault_n, h & armed & fault_n};
    assign uio_out = {cnt[3:0], lsync, led};
    assign uio_oe  = 8'hFF;
    wire _unused = &{uio_in, ui_in[7:4], 1'b0};
endmodule
