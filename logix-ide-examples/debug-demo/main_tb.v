// Testbench for debug-demo: with a fade step every 2 clock cycles, the fade
// goes up to 255, turns, goes down to 0 and turns again; a higher speed
// makes it step faster; and the LED is lit for brightness clock cycles out
// of every 256. The nets the Debugger drives on the board (speed, reverse)
// keep the design's values here.

`timescale 1ns / 1ps

// Reports a failed check with the actual and expected values. Not fatal.
`define EXPECT_EQ(actual_val, expected_val) if ((actual_val) !== (expected_val)) $error("%s is %0h, expected %0h", `"actual_val`", (actual_val), (expected_val));

module main_tb;

  // The design's ports.
  reg clk = 1'b0;
  wire [2:0] rgb_led;

  // A fade step every 2 clock cycles, so the test runs quickly: the 8-bit
  // timer overflows every 2 clock cycles with a speed of 128.
  main #(.SPEED(128), .TIMER_BITS(8)) dut (
    .clk(clk),
    .rgb_led(rgb_led)
  );

  // The same design at the top speed, 255, for the speed check. Its LEDs
  // aren't checked.
  main #(.SPEED(255), .TIMER_BITS(8)) fast (
    .clk(clk),
    .rgb_led()
  );

  // The board's 12 MHz clock: a period of 83.333 ns.
  always #41.667 clk = !clk;

  // Clock cycles the LED's green was lit, out of 256.
  integer lit = 0;
  // Clock cycles the PWM count was below the brightness, out of 256.
  integer below = 0;

  initial begin
    $dumpvars(0, main_tb);

    // At first the fade is at 0, going up, and the LED is off.
    #1;
    `EXPECT_EQ(dut.level, 8'd0)
    `EXPECT_EQ(dut.direction, 1'b0)
    `EXPECT_EQ(rgb_led, 3'b111)

    // At speed 255, the top speed the Debugger can drive, the timer
    // overflows on almost every clock cycle: 10 clock cycles take 10 steps.
    wait (fast.level == 8'd10);
    @(negedge clk);
    repeat (10) @(negedge clk);
    `EXPECT_EQ(fast.level, 8'd20)

    // Up to 255, then it turns and goes down.
    wait (dut.level == 8'd255);
    `EXPECT_EQ(dut.direction, 1'b0)
    wait (dut.direction == 1'b1);
    #1;
    `EXPECT_EQ(dut.level, 8'd255)

    // Down to 0, then it turns and goes up again.
    wait (dut.level == 8'd0);
    wait (dut.direction == 1'b0);

    // At the top, a quarter of the intensity gives a quarter of the
    // brightness: 254 * 254 / 256 is 252, and a quarter of it 63.
    wait (dut.level == 8'd254);
    // brightness follows level two clock cycles later.
    repeat (2) @(posedge clk);
    #1;
    `EXPECT_EQ(dut.brightness, 8'd63)

    // The PWM: over 256 clock cycles, the LED's green is lit as many clock
    // cycles as the PWM count was below the brightness.
    wait (dut.level == 8'd200);
    repeat (256) begin
      @(negedge clk);
      if (dut.pwm_count < dut.brightness) below = below + 1;
      @(posedge clk);
      #1;
      if (rgb_led[1] == 1'b0) lit = lit + 1;
    end
    `EXPECT_EQ(lit, below)

    // Red and blue are held off.
    `EXPECT_EQ(rgb_led[0], 1'b1)
    `EXPECT_EQ(rgb_led[2], 1'b1)

    // Add your own checks here.

    // Run on for a little more of the fade.
    repeat (200) @(posedge clk);

    $display("End of simulation");
    $finish;
  end

endmodule
