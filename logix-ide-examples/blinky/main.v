// Blinky for the pico2-ice: the RGB LED blinks in green, about once a
// second (on for about 0.7 seconds, then off for as long).

module main #(
  // The counter's width. Its top bit changes every 2^(N-1) clock cycles:
  // with N = 24 at 12 MHz, a blink (on and off) takes about 1.4 seconds.
  parameter N = 24
) (
  input clk,            // 12 MHz clock.
  output [2:0] rgb_led  // RGB LED: [0] red, [1] green, [2] blue, lit when 0.
);

  // A free-running counter: it counts clock cycles, starting at 0, and
  // goes back to 0 after its highest value.
  reg [N-1:0] counter = 0;

  always @(posedge clk) begin
    counter <= counter + 1'b1;
  end

  // The counter's top bit lights green: off for the first half of the count,
  // on for the second half. Red and blue are held off.
  wire red_on = 1'b0;
  wire green_on = counter[N-1];
  wire blue_on = 1'b0;

  // The RGB LED is wired to the FPGA's RGB LED driver pads, which only the
  // driver cell, SB_RGBA_DRV, can use. It sinks a small current through each
  // color while its input is 1, lighting it. Its settings: half current mode
  // (CURRENT_MODE "0b1") and the lowest current, 2 mA, on each pad.
`ifdef SYNTHESIZE
  SB_RGBA_DRV #(
    .CURRENT_MODE("0b1"),
    .RGB0_CURRENT("0b000001"),
    .RGB1_CURRENT("0b000001"),
    .RGB2_CURRENT("0b000001")
  ) led_driver (
    .CURREN(1'b1),        // Turn the driver on.
    .RGBLEDEN(1'b1),      // Turn its outputs on.
    .RGB2PWM(red_on),     // Red is on pad RGB2.
    .RGB0PWM(green_on),   // Green is on pad RGB0.
    .RGB1PWM(blue_on),    // Blue is on pad RGB1.
    .RGB2(rgb_led[0]),
    .RGB0(rgb_led[1]),
    .RGB1(rgb_led[2])
  );
`else
  // Simulation only: the simulator has no model of the driver, so this does
  // what it does on the board: a pad goes to 0 (lit) while its color is on.
  assign rgb_led = {!blue_on, !green_on, !red_on};
`endif

endmodule
