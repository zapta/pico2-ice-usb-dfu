// RGB LED colors, on the pico2-ice (DFU): the RGB LED shows red, then green, then blue, then goes
// off, about 1.4 seconds each, and starts again, through the FPGA's RGB LED driver. It shows that
// each color of the LED works and is wired where the board says. Each color is dimmed by
// pulse width modulation (PWM), since fully on it's hard on the eyes.

module main #(
    // The timer's width, without the step's 2 bits: the smallest N with 2^N at least the clock's
    // frequency (12 MHz), so each step lasts 16,777,216 clock cycles, about 1.4 seconds.
    parameter N = 24,
    // Each color's brightness: the share of the time it's lit, in steps out of 4096, by pulse
    // width modulation (PWM), too fast to see. The same tops as rgb-fade's, so both examples
    // peak alike, and the three colors look alike. Fully on, 4096, is hard on the eyes.
    parameter [11:0] RED_MAX = 484,
    parameter [11:0] GREEN_MAX = 304,
    parameter [11:0] BLUE_MAX = 972
) (
    input        clk,     // 12 MHz clock
    output [2:0] rgb_led  // RGB LED: [0] red, [1] green, [2] blue, each lit when 0
);

  // The timer: a free-running counter of clock cycles. It wraps around to 0
  // after the last step, and the steps start again.
  reg [N+1:0] counter = 0;

  always @(posedge clk) begin
    counter <= counter + 1'b1;
  end

  // The step: the counter's top 2 bits, 0 red, 1 green, 2 blue, 3 off.
  wire [1:0] step = counter[N+1:N];

  // The dimming: pulse width modulation (PWM). A 12-bit counter runs
  // from 0 to 4095 again and again, and the step's color is lit while
  // it's below the color's top (RED_MAX, GREEN_MAX or BLUE_MAX).
  reg [11:0] pwm = 0;

  always @(posedge clk) begin
    pwm <= pwm + 1'b1;
  end

  wire [11:0] top = (step == 2'd0) ? RED_MAX : (step == 2'd1) ? GREEN_MAX : BLUE_MAX;
  wire lit = (pwm < top);

  // Each color is lit alone in its step, dimmed.
  wire red_on = lit && (step == 2'd0);
  wire green_on = lit && (step == 2'd1);
  wire blue_on = lit && (step == 2'd2);

  // The LED is wired to the FPGA's RGB LED driver (SB_RGBA_DRV), which
  // sinks a set current through each color while its PWM input is 1, so
  // the LED needs no resistors. Half current mode and the lowest current,
  // 2 mA per color: bright enough, and easy on the eyes.
`ifdef SYNTHESIZE
  SB_RGBA_DRV #(
      .CURRENT_MODE("0b1"),       // half current mode
      .RGB0_CURRENT("0b000001"),  // 2 mA
      .RGB1_CURRENT("0b000001"),  // 2 mA
      .RGB2_CURRENT("0b000001")   // 2 mA
  ) led_driver (
      .CURREN  (1'b1),  // turn the driver's current source on
      .RGBLEDEN(1'b1),  // and its outputs
      .RGB0PWM (green_on),
      .RGB1PWM (blue_on),
      .RGB2PWM (red_on),
      .RGB0    (rgb_led[1]),  // pad RGB0: green
      .RGB1    (rgb_led[2]),  // pad RGB1: blue
      .RGB2    (rgb_led[0])   // pad RGB2: red
  );
`else
  // Simulation only: the simulator has no model of the driver. It pulls a
  // color's pin to 0, lighting it, while that color's PWM input is 1.
  assign rgb_led = ~{blue_on, green_on, red_on};
`endif

endmodule
