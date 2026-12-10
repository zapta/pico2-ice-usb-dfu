// Testbench for the two serial ports example. It plays the computer's part
// on the design's serial port (UART A): it types characters and reads their
// echo. It checks that:
//   - each character typed is echoed back;
//   - the count and the last character follow what was typed.
//
// uppercase isn't checked: only the Debugger drives it.
//
// To keep the run short, it uses a fast baud rate (1 Mbit/s, so a bit is 12
// clock cycles). Run Tests checks it; Simulate shows the signals.

`timescale 1ns / 1ps

// Reports an error, with both values, when actual_val isn't expected_val.
`define EXPECT_EQ(actual_val, expected_val) if ((actual_val) !== (expected_val)) $error("expected %h, got %h", (expected_val), (actual_val));

module main_tb;

  localparam CYCLES_PER_BIT = 12;  // 12 MHz / 1 Mbit/s.

  reg clk = 1'b0;
  reg uart_rx = 1'b1;   // The computer's TX line, idle high.
  wire uart_tx;

  main #(.BAUD(1_000_000)) dut (
    .clk(clk), .uart_tx(uart_tx), .uart_rx(uart_rx)
  );

  // The board's 12 MHz clock: a period of 83.333 ns.
  always #41.667 clk = ~clk;

  // Reads one character from the board, as the computer would: waits for
  // the start bit, then reads each bit in its middle.
  task read_char(output [7:0] c);
    integer i;
    begin
      @(negedge uart_tx);
      repeat (CYCLES_PER_BIT / 2) @(posedge clk);
      `EXPECT_EQ(uart_tx, 1'b0)  // Start bit.
      for (i = 0; i < 8; i = i + 1) begin
        repeat (CYCLES_PER_BIT) @(posedge clk);
        c[i] = uart_tx;          // Data bits, least significant first.
      end
      repeat (CYCLES_PER_BIT) @(posedge clk);
      `EXPECT_EQ(uart_tx, 1'b1)  // Stop bit.
    end
  endtask

  // Types one character to the board: start bit, 8 data bits (least
  // significant first), stop bit.
  task type_char(input [7:0] c);
    integer i;
    begin
      uart_rx = 1'b0;
      repeat (CYCLES_PER_BIT) @(posedge clk);
      for (i = 0; i < 8; i = i + 1) begin
        uart_rx = c[i];
        repeat (CYCLES_PER_BIT) @(posedge clk);
      end
      uart_rx = 1'b1;
      repeat (CYCLES_PER_BIT) @(posedge clk);
    end
  endtask

  // Types a character and reads its echo at the same time.
  task type_and_check_echo(input [7:0] c);
    reg [7:0] echoed;
    begin
      fork
        type_char(c);
        read_char(echoed);
      join
      `EXPECT_EQ(echoed, c)
      `EXPECT_EQ(dut.last_char, c)
    end
  endtask

  initial begin
    $dumpvars(0, main_tb);

    repeat (2) @(posedge clk);
    `EXPECT_EQ(uart_tx, 1'b1)          // The line is idle (high).
    `EXPECT_EQ(dut.char_count, 16'd0)  // Nothing received yet.

    // Each character is echoed unchanged, and counted.
    type_and_check_echo("a");
    type_and_check_echo("B");
    type_and_check_echo("3");
    `EXPECT_EQ(dut.char_count, 16'd3)

    // Add your own checks here.

    $display("End of simulation");
    $finish;
  end

endmodule
