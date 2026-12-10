// Checks that 'actual_val' equals 'expected_val'. On a mismatch, reports
// an error with both values. Run Tests stops at the first error; Simulate
// runs to the end so the signals can be viewed.
`define EXPECT_EQ(actual_val, expected_val) if ((actual_val) !== (expected_val)) $error("expected 'h%h, actual 'h%h", (expected_val), (actual_val));

`timescale 1ns / 1ps

module main_tb;

  // The clock: 12 MHz, as on the board.
  reg clk = 0;
  always #41.667 clk = ~clk;

  // The RGB LED: [0] red, [1] green, [2] blue, each lit when 0.
  wire [2:0] rgb_led;

  // The step being checked (0 red, 1 green, 2 blue, 3 off, then again),
  // and the LED's pins expected in it.
  integer step = 0;
  reg [2:0] expected = 3'b111;

  // The design, with N = 2: each step lasts 4 clock cycles.
  // The PWM counter stays below every color's top in the 32 cycles
  // checked, so each color is lit all through its step.
  main #(
      .N(2)
  ) dut (
      .clk    (clk),
      .rgb_led(rgb_led)
  );

  initial begin
    $dumpvars(0, main_tb);

    // Two rounds of the 4 steps, 32 clock cycles: each step's LED is
    // checked in its middle.
    for (step = 0; step < 8; step = step + 1) begin
      repeat (2) @(posedge clk);
      #1;
      case (step % 4)
        0: expected = 3'b110;  // red alone
        1: expected = 3'b101;  // green alone
        2: expected = 3'b011;  // blue alone
        default: expected = 3'b111;  // all off
      endcase
      `EXPECT_EQ(rgb_led, expected)
      repeat (2) @(posedge clk);
    end

    // Add your own checks here.

    $display("End of simulation");
    $finish;
  end

endmodule
