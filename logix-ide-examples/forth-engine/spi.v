// spi: a byte port for an SPI device, such as the board's flash memory.
//
// SPI sends and receives at the same time: each clock pulse on sck sends one
// bit out (on mosi) and takes one bit in (from miso), most significant bit
// first. This module sends a byte and gets the byte that came back, at half
// the clock's frequency (6 MHz from 12 MHz). It's mode 0: sck rests low,
// each bit goes out while sck is low and is read as sck rises.
//
// It doesn't know any device's commands: the program writes them byte by
// byte, and chooses when the device listens with chip select (cs_n is 0 while
// selected).

module spi (
  input clk,
  input start,              // 1 for one cycle: send tx_byte (ignored while busy).
  input [7:0] tx_byte,      // The byte to send.
  output reg [7:0] rx_byte = 8'd0,  // The last byte received.
  output busy,              // 1 while a byte is being sent.
  input select,             // 1: select the device (cs_n low).
  // The SPI lines.
  output cs_n,              // Chip select, low while selected.
  output sck,               // The SPI clock.
  output mosi,              // Data out, to the device.
  input miso                // Data in, from the device.
);

  // Counts the 16 half bits of a byte: sck is the count's lowest bit, so it
  // rises in the middle of each bit. 0 when idle.
  reg [4:0] half_bits = 5'd0;
  reg [7:0] shift = 8'd0;   // The byte going out, its next bit on top.

  assign busy = (half_bits != 5'd0);
  assign sck = half_bits[0];
  assign mosi = shift[7];
  assign cs_n = !select;

  always @(posedge clk) begin
    if (!busy) begin
      if (start) begin
        shift <= tx_byte;
        half_bits <= 5'd16;
      end
    end else begin
      half_bits <= half_bits - 5'd1;
      if (half_bits[0]) begin
        // sck is high and goes low: the device has read the bit: read its
        // bit and move to the next.
        shift <= {shift[6:0], 1'b0};
        rx_byte <= {rx_byte[6:0], miso};
      end
    end
  end

endmodule
