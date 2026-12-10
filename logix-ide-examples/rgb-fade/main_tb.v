// Testbench for the pico2-ice's RGB fade. With a fade step every 2 clock
// cycles, it runs four fades (red, green, blue, then red again) and checks,
// every clock cycle, that:
//   - the LED is off, or lit in the fade's color only;
//   - the color is lit exactly while the PWM counter is below the duty;
//   - the duty rises, then falls, and never goes above the color's top;
//   - each fade reaches exactly that top, and the next color follows.

`timescale 1ns / 1ps

// Checks that 'actual_val' equals 'expected_val'. On a mismatch, reports
// an error with both values. Run Tests stops at the first error; Simulate
// runs to the end so the signals can be viewed.
`define EXPECT_EQ(actual_val, expected_val) if ((actual_val) !== (expected_val)) $error("expected 'h%h, actual 'h%h", (expected_val), (actual_val));

module main_tb;

  // Each color's top, as in main.v.
  localparam RED_MAX = 484;
  localparam GREEN_MAX = 304;
  localparam BLUE_MAX = 972;

  reg clk = 1'b0;
  wire [2:0] rgb_led;

  // A fade step every 2 clock cycles, so the test runs quickly.
  main #(
    .STEP(2),
    .RED_MAX(RED_MAX),
    .GREEN_MAX(GREEN_MAX),
    .BLUE_MAX(BLUE_MAX)
  ) dut (
    .clk(clk),
    .rgb_led(rgb_led)
  );

  // The board's 12 MHz clock: a period of 83.333 ns.
  always #41.667 clk = ~clk;

  // The highest duty a color can reach: its top, scaled by the gamma
  // curve's highest value, 65535 of 65536.
  function [11:0] top_duty(input [1:0] c);
    begin
      case (c)
        2'd0: top_duty = 65535 * RED_MAX / 65536;
        2'd1: top_duty = 65535 * GREEN_MAX / 65536;
        default: top_duty = 65535 * BLUE_MAX / 65536;
      endcase
    end
  endfunction

  reg [1:0] last_color = 2'd0;   // The color in the clock cycle before.
  reg [11:0] last_duty = 12'd0;  // The duty in the clock cycle before.
  reg [11:0] highest = 12'd0;    // The highest duty of the current fade.
  integer fades = 0;             // Fades done.
  integer c = 0;                 // A color, in loops.

  initial begin
    $dumpvars(0, main_tb);

    while (fades < 4) begin
      @(negedge clk);

      // The LED is off, or lit in the fade's color only.
      for (c = 0; c < 3; c = c + 1) begin
        if (c != dut.color) `EXPECT_EQ(rgb_led[c], 1'b1)
      end

      // The color is lit (0) exactly while the PWM counter is below the duty.
      `EXPECT_EQ(rgb_led[dut.color], !(dut.pwm < dut.duty))

      // The duty never goes above the color's top.
      `EXPECT_EQ(dut.duty <= top_duty(dut.color), 1'b1)

      if (dut.color != last_color) begin
        // A fade ended: it reached exactly its color's top, and the next
        // color follows (red after blue).
        `EXPECT_EQ(highest, top_duty(last_color))
        `EXPECT_EQ(dut.color, (last_color == 2'd2) ? 2'd0 : last_color + 2'd1)
        fades = fades + 1;
        highest = 12'd0;
      end else if (dut.rising) begin
        // While rising, the duty never goes down.
        `EXPECT_EQ(dut.duty >= last_duty, 1'b1)
      end else begin
        // While falling, it never goes up.
        `EXPECT_EQ(dut.duty <= last_duty, 1'b1)
      end

      if (dut.duty > highest) highest = dut.duty;
      last_color = dut.color;
      last_duty = dut.duty;
    end

    // Add your own checks here.

    $display("End of simulation");
    $finish;
  end

endmodule
