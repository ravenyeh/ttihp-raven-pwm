// Tang Nano 9K 預演用外殼。時脈 27 MHz；測試程式的 CLK_HZ 要改成 27e6。
module top (
    input  wire clk,             // 板上 27 MHz
    input  wire btn_n,           // S1：重置
    input  wire [3:0] ui,        // SCLK, MOSI, CS_N, FAULT_N
    output wire [7:0] uo,
    output wire [2:0] led,       // 外接 RGB，串 1 kΩ
    output wire [5:0] board_led  // 板上 LED，低電位亮
);
    reg [7:0] por = 0;
    wire rst_n = &por;
    always @(posedge clk) if (!btn_n) por <= 0; else if (!rst_n) por <= por + 1'b1;
    wire [7:0] uio, oe;
    tt_um_raven_pwm chip (.ui_in({4'b0, ui}), .uo_out(uo), .uio_in(8'b0), .uio_out(uio), .uio_oe(oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));
    assign led = uio[2:0];
    assign board_led = ~{uo[7], uo[2], uo[0], uio[2:0]};  // RUN, LOCKED, PWM_H, B, G, R
endmodule
