// debug-demo for the pico2-ice: demonstrates the use of the debugger.
// The RGB LED breathes in green; click Debug (the bug button) to watch the
// fade as it runs on the board and drive some of its nets.

module main #(
  // The fade's speed at start. The breath takes about 89 / speed seconds:
  // 22 gives about 4 seconds. The testbench uses other values to run
  // quickly.
  parameter integer SPEED = 22,
  // The fade's timer width, 8 or more.
  parameter integer TIMER_BITS = 21
) (
  input clk,          // 12 MHz clock
  output [2:0] rgb_led   // RGB LED: [0] red, [1] green, [2] blue, lit when 0
);

  // The fade's speed, 0 to 255: 0 stops it, a higher value makes it faster.
  // Nothing in the design changes it, but the Debugger can drive it.
  wire [7:0] speed = SPEED[7:0];

  // The timer adds speed every clock cycle. Each time it overflows, step
  // is high for one clock cycle, and the fade takes a step.
  reg [TIMER_BITS-1:0] timer = 0;
  wire [TIMER_BITS:0] sum = {1'b0, timer} + {{(TIMER_BITS - 7){1'b0}}, speed};
  wire step = sum[TIMER_BITS];

  // The fade: level goes from 0 up to 255 and back down to 0, one step at a
  // time. direction says which way it's going: 0 up (brighter), 1 down
  // (dimmer).
  reg [7:0] level = 8'd0;
  reg direction = 1'b0;

  // Turns the fade around at once while it's 1. Nothing in the design
  // sets it: the Debugger's Pulse sets it to 1 for one clock cycle.
  wire reverse = 1'b0;

  always @(posedge clk) begin
    timer <= sum[TIMER_BITS-1:0];

    if (reverse) begin
      // Turned around by hand.
      direction <= !direction;
    end else if (step) begin
      if (direction == 1'b0 && level == 8'd255) begin
        // At the top: start getting dimmer.
        direction <= 1'b1;
      end else if (direction == 1'b1 && level == 8'd0) begin
        // At the bottom: start getting brighter.
        direction <= 1'b0;
      end else if (direction == 1'b0) begin
        level <= level + 1'b1;
      end else begin
        level <= level - 1'b1;
      end
    end
  end

  // The LED's top brightness, 0 to 255: 64 is a quarter.
  wire [7:0] intensity = 8'd64;

  // The LED's brightness, 0 to 255: the level squared (and divided by
  // 256), because the eye sees small changes in dim light much more than
  // in bright light. A straight ramp looks like it rushes up and then
  // stays bright; the squared one looks even. It's then scaled by
  // intensity (and divided by 256 again). Each multiplication gets a
  // clock cycle of its own, squared and then brightness, since both in one
  // cycle would be too slow for a fast clock, such as 100 MHz: brightness
  // follows level two clock cycles later, far too soon to see.
  reg [15:0] squared = 16'd0;
  wire [15:0] scaled = squared[15:8] * intensity;
  reg [7:0] brightness = 8'd0;

  always @(posedge clk) begin
    squared <= level * level;
    brightness <= scaled[15:8];
  end

  // Pulse width modulation (PWM): the LED is switched on for brightness
  // clock cycles out of every 256, about 47,000 times a second, far too
  // fast to see, so it looks dimmer or brighter. pwm is 1 while the LED
  // is on.
  reg [7:0] pwm_count = 8'd0;
  reg pwm = 1'b0;

  always @(posedge clk) begin
    pwm_count <= pwm_count + 1'b1;
    pwm <= pwm_count < brightness;
  end

  // pwm lights green; red and blue are held off.
  wire red_on = 1'b0;
  wire green_on = pwm;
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
