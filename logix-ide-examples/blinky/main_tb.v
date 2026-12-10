// Testbench for the pico2-ice's blinky. With a 4-bit counter, the LED
// changes every 8 clock cycles: it checks that green is off at first, on
// after 8 clock cycles and off again after 16, and that red and blue stay
// off.

`timescale 1ns / 1ps

// Reports an error, with both values, when actual_val isn't expected_val.
`define EXPECT_EQ(actual_val, expected_val) if ((actual_val) !== (expected_val)) $error("expected %h, got %h", (expected_val), (actual_val));

module main_tb;

  reg clk = 1'b0;
  wire [2:0] rgb_led;

  // A 4-bit counter, so the test runs quickly.
  main #(.N(4)) dut (
    .clk(clk),
    .rgb_led(rgb_led)
  );

  // The board's 12 MHz clock: a period of 83.333 ns.
  always #41.667 clk = ~clk;

  initial begin
    $dumpvars(0, main_tb);

    // At first, green is off (the LED is lit by a 0).
    #1;
    `EXPECT_EQ(rgb_led[1], 1'b1)

    // After 8 clock cycles, green is on.
    repeat (8) @(posedge clk);
    #1;
    `EXPECT_EQ(rgb_led[1], 1'b0)

    // After 16, it's off again.
    repeat (8) @(posedge clk);
    #1;
    `EXPECT_EQ(rgb_led[1], 1'b1)

    // Red and blue are held off.
    `EXPECT_EQ(rgb_led[0], 1'b1)
    `EXPECT_EQ(rgb_led[2], 1'b1)

    // Add your own checks here.

    // Run on to 32 clock cycles, two whole blinks.
    repeat (16) @(posedge clk);

    $display("End of simulation");
    $finish;
  end

endmodule
