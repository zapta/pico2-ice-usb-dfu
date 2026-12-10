// Testbench for the pico2-ice's bare minimum design: it runs the design for
// a few clock cycles and checks that the RGB LED stays off. Add your own
// checks as you add logic.

`timescale 1ns / 1ps

// Reports an error, with both values, when actual_val isn't expected_val.
`define EXPECT_EQ(actual_val, expected_val) if ((actual_val) !== (expected_val)) $error("expected %h, got %h", (expected_val), (actual_val));

module main_tb;

  reg clk = 1'b0;
  reg button = 1'b1;  // Not pressed (the button gives 0 while pressed).
  wire [2:0] rgb_led;

  main dut (
    .clk(clk),
    .rgb_led(rgb_led),
    .button(button)
  );

  // The board's 12 MHz clock: a period of 83.333 ns.
  always #41.667 clk = ~clk;

  initial begin
    $dumpvars(0, main_tb);

    repeat (32) @(posedge clk);
    #1;
    `EXPECT_EQ(rgb_led, 3'b111)  // The RGB LED is off: every color at 1.

    // Add your own checks here.

    $display("End of simulation");
    $finish;
  end

endmodule
