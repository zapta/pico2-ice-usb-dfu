// RGB fade for the pico2-ice: the RGB LED fades in and out, one color at a
// time, red, then green, then blue, about 4 seconds each.
//
// The LED's brightness is set by pulse width modulation (PWM): it's switched
// on for part of every 4096 clock cycles, far too fast to see, so it looks
// dimmer or brighter. A fade that moved the on time in equal steps would
// look like it jumps out of black and then hardly changes near the top,
// since the eye sees small changes in dim light much more than in bright
// light. So the fade goes through a gamma curve (gamma.v), a table in block
// RAM, and looks even to the eye from off to the top.
//
// Each color has its own top brightness (RED_MAX, GREEN_MAX, BLUE_MAX), in
// PWM steps out of 4096, so the three look alike and not too bright. To tune
// them, change one at a time and compare the colors by eye. To make all
// three look X times as bright, multiply each by X^2.5 (and they take
// X^2.5 times the power): twice as bright is about 5.7 times the values.

module main #(
  // Clock cycles per fade step. A color rises and falls in 4,094 steps:
  // 11724 at 12 MHz makes it about 4 seconds.
  parameter STEP = 11724,
  // Each color's top, in PWM steps out of 4096.
  // Each color's top: 4 times the iCESugar v1.5's, whose LED is much brighter.
  parameter RED_MAX = 484,
  parameter GREEN_MAX = 304,
  parameter BLUE_MAX = 972
) (
  input clk,            // 12 MHz clock.
  output [2:0] rgb_led  // RGB LED: [0] red, [1] green, [2] blue, lit when 0.
);

  // ---------------------------------------------------------------------
  // The PWM counter
  // ---------------------------------------------------------------------

  // Counts 0 to 4095 and starts over. A color is on while it's below the
  // duty, below.
  reg [11:0] pwm = 12'd0;

  always @(posedge clk) begin
    pwm <= pwm + 12'd1;
  end

  // ---------------------------------------------------------------------
  // The fade
  // ---------------------------------------------------------------------

  // fade goes from 0 up to 2047 and back to 0, one step every STEP clock
  // cycles; then the next color does the same. color: 0 red, 1 green,
  // 2 blue.
  //
  // Every register here starts at 0, since some FPGAs, such as this
  // board's iCE40, can only start a register at 0. So the fade's direction
  // is stored as falling, 0 at the start, and rising is made from it.
  reg [15:0] timer = 16'd0;   // 16 bits count up to 65,535, enough for STEP.
  reg [10:0] fade = 11'd0;
  reg falling = 1'b0;         // 1 while the fade goes down.
  wire rising = !falling;     // 1 while the fade goes up.
  reg [1:0] color = 2'd0;

  always @(posedge clk) begin
    if (timer == STEP - 1) begin
      timer <= 16'd0;
      if (rising) begin
        // Up one step; at the top, 2047, turn around.
        fade <= fade + 11'd1;
        if (fade == 11'd2046) falling <= 1'b1;
      end else begin
        // Down one step; back at 0, rise again in the next color.
        fade <= fade - 11'd1;
        if (fade == 11'd1) begin
          falling <= 1'b0;
          color <= (color == 2'd2) ? 2'd0 : color + 2'd1;
        end
      end
    end else begin
      timer <= timer + 16'd1;
    end
  end

  // ---------------------------------------------------------------------
  // The gamma function
  // ---------------------------------------------------------------------

  // Its input is the fade's top 8 bits; its output, 0 to 65535, comes one
  // clock cycle later.
  wire [7:0] gamma_in = fade[10:3];
  wire [15:0] gamma_out;

  gamma gamma_table (
    .clk(clk),
    .index(gamma_in),
    .value(gamma_out)
  );

  // ---------------------------------------------------------------------
  // The duty: how many of every 4096 clock cycles the color is on
  // ---------------------------------------------------------------------

  // The current color's top.
  wire [11:0] color_max = (color == 2'd0) ? RED_MAX[11:0]
                        : (color == 2'd1) ? GREEN_MAX[11:0]
                        : BLUE_MAX[11:0];

  // The gamma curve scaled to the color's top: gamma_out * color_max / 65536.
  wire [27:0] scaled = gamma_out * color_max;
  // A register, one clock behind: the long path from the gamma table
  // through the multiplication ends here, so the clock speed the build
  // reports counts it, and a debug build that watches the LED nets reports
  // the same speed.
  reg [11:0] duty = 12'd0;
  always @(posedge clk) duty <= scaled[27:16];

  // ---------------------------------------------------------------------
  // The LED
  // ---------------------------------------------------------------------

  // The current color is on while the PWM counter is below the duty; the
  // others are off.
  wire on = pwm < duty;
  wire red_on = on && color == 2'd0;
  wire green_on = on && color == 2'd1;
  wire blue_on = on && color == 2'd2;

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
