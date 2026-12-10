// Two serial ports at once, for the pico2-ice: the design's own serial port
// on UART A (uart), and the debugger on UART B (uart2), the board's two USB
// serial ports.
//
// What it does:
//   - Every character you type is sent back to you (an "echo").
//   - It counts the characters you type (char_count) and keeps the last one
//     (last_char), for the debugger to show.
//   - uppercase, a wire at 0 that the debugger drives, echoes letters in
//     uppercase while it's 1.
//
// To try it: upload it, open Tools > Serial Monitor (115200 baud) on the
// board's port for interface 2 (UART A) and type. Then click Debug (the bug
// button): the debugger uses the port for interface 0 (UART B), so the
// Serial Monitor keeps working while you watch the count and drive
// uppercase.

module main #(
  parameter BAUD = 115_200    // Serial speed, in bits per second.
) (
  input clk,          // 12 MHz clock.
  output uart_tx,     // Serial line to the computer (UART A).
  input uart_rx       // Serial line from the computer (UART A).
);

  // ---------------------------------------------------------------------
  // The serial port: a transmitter and a receiver
  // ---------------------------------------------------------------------

  wire [7:0] tx_data;     // The character to send.
  wire tx_valid;          // 1: there's a character to send.
  wire tx_ready;          // 1: the transmitter can take a character.
  wire [7:0] rx_data;     // The last character received.
  wire rx_valid;          // 1 for one cycle when a character arrives.

  uart_tx #(.CLK_HZ(12_000_000), .BAUD(BAUD)) sender (
    .clk(clk),
    .data(tx_data), .valid(tx_valid), .ready(tx_ready), .tx(uart_tx)
  );

  uart_rx #(.CLK_HZ(12_000_000), .BAUD(BAUD)) receiver (
    .clk(clk),
    .rx(uart_rx), .data(rx_data), .valid(rx_valid), .error()
  );

  // ---------------------------------------------------------------------
  // What the debugger shows: a count of the characters, and the last one
  // ---------------------------------------------------------------------

  reg [15:0] char_count = 16'd0;
  reg [7:0] last_char = 8'd0;
  always @(posedge clk) begin
    if (rx_valid) begin
      char_count <= char_count + 16'd1;
      last_char <= rx_data;
    end
  end

  // ---------------------------------------------------------------------
  // What the debugger drives: uppercase
  // ---------------------------------------------------------------------

  // At 0 the echo is unchanged. The debugger drives it to 1 to echo the
  // letters a to z as A to Z.
  wire uppercase = 1'b0;

  wire is_lowercase = rx_data >= "a" && rx_data <= "z";
  wire [7:0] echoed = (uppercase && is_lowercase) ? rx_data - 8'd32 : rx_data;

  // ---------------------------------------------------------------------
  // The echo
  // ---------------------------------------------------------------------

  // A received character waits here until the transmitter can send it back.
  // If you type faster than it's sent, the newer character replaces the
  // waiting one.
  reg echo_waiting = 1'b0;
  reg [7:0] echo_char = 8'd0;

  assign tx_valid = echo_waiting;
  assign tx_data = echo_char;

  always @(posedge clk) begin
    if (rx_valid) begin
      echo_waiting <= 1'b1;
      echo_char <= echoed;
    end else if (tx_valid && tx_ready) begin
      echo_waiting <= 1'b0;
    end
  end

endmodule
