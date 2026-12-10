// Forth for the pico2-ice: a small computer, made in the FPGA, that runs a
// Forth system you talk to over the USB serial port.
//
// Forth is a programming language you type at, one line at a time: each word
// runs as soon as you press Enter, and you make new words out of old ones.
// To try it: upload it, open Tools > Serial Monitor (115200 baud), press
// Enter, and type, for example:
//
//   2 3 + .          prints 5
//   4 LED!           lights the LED red (2 green, 1 blue, 0 off)
//   : BLINK  10 0 DO  4 LED! 200 MS  0 LED! 200 MS  LOOP ;
//   BLINK            blinks red 10 times
//   HELP             lists what you can type, and HELP <word> explains one
//   SAVE             keeps your words in the board's flash memory
//
// README.md, in the project's folder (Project > Show Project Folder), has a
// benchmark that times the CPU.
//
// Ctrl-C stops a word that runs forever (the CPU starts over, keeping your
// words).
//
// Which port: the board's RP2350 firmware gives two USB serial ports, UART A
// and UART B, so computers list two serial ports for it. Use UART A, usually
// the second of the two. If Enter brings no greeting, try the other.
//
// What's inside:
//   - cpu.v: a 16-bit stack CPU, made to run Forth.
//   - Memory: 8 KB of RAM, which starts with the Forth system (forth.hex),
//     and a 4 KB help text (help.hex). Both are made from forth.fs by
//     make-image.py.
//   - uart.v: the serial port, with a 256-byte queue for what you type.
//   - spi.v: the port to the board's flash memory, where SAVE keeps your
//     words.
//   - The RGB LED and a millisecond counter.
//
// The CPU sees everything at byte addresses (hex):
//
//   0000-1FFF  RAM: the Forth system, your words, the line you type.
//   8000-8FFF  The help text (read only).
//   F000       Serial data: a read takes the next byte you typed; a write
//              sends a byte.
//   F002       Serial status: bit 0, a byte has arrived; bit 1, sending.
//   F010       LED: bit 2 red, bit 1 green, bit 0 blue (1 lights it).
//   F020       Flash data: a write sends a byte; a read gives the byte that
//              came back.
//   F022       Flash control: bit 0 selects the flash, bit 1 is 1 while a
//              byte is being sent, bit 15 is 1 since this board has flash
//              the program can reach.
//   F030       Milliseconds since the start (counts up, wraps around).

module main #(
  parameter CLK_HZ = 12_000_000,      // The clock's frequency.
  parameter BAUD = 115_200,           // Serial speed, in bits per second.
  parameter CYCLES_PER_MS = CLK_HZ / 1000  // Clock cycles in a millisecond.
) (
  input clk,              // 12 MHz clock.
  output uart_tx,         // Serial line to the computer.
  input uart_rx,          // Serial line from the computer.
  output [2:0] rgb_led,   // RGB LED: [0] red, [1] green, [2] blue, lit when 0.
  // The board's SPI flash memory, which also holds the FPGA's design.
  output flash_cs_n,      // Chip select, low while selected.
  output flash_sck,       // SPI clock.
  output flash_mosi,      // Data to the flash.
  input flash_miso        // Data from the flash.
);

  // ---------------------------------------------------------------------
  // The CPU
  // ---------------------------------------------------------------------

  wire [15:0] addr;       // Byte address.
  wire [15:0] wdata;      // Value to write.
  wire write_cell;        // 1: write wdata to the cell at addr.
  wire write_byte;        // 1: write wdata's low byte to the byte at addr.
  wire read;              // 1: a data read.
  wire [15:0] rdata;      // The value read, one cycle after the address.
  wire ctrl_c;            // 1 for one cycle when Ctrl-C arrives.

  cpu cpu (
    .clk(clk), .restart(ctrl_c),
    .addr(addr), .wdata(wdata), .write_cell(write_cell),
    .write_byte(write_byte), .read(read), .rdata(rdata)
  );

  // Which part of the address space addr is in.
  wire in_ram = (addr[15:13] == 3'b000);    // 0000-1FFF
  wire in_io = (addr[15:12] == 4'hF);       // F000-FFFF
  wire io_write = in_io && (write_cell || write_byte);
  wire io_read = in_io && read;

  // ---------------------------------------------------------------------
  // RAM: 4096 cells of 16 bits, starting with the Forth system
  // ---------------------------------------------------------------------

  reg [15:0] ram [0:4095];
  initial $readmemh("forth.hex", ram);

  reg [15:0] ram_out = 16'd0;
  wire [11:0] ram_cell = addr[12:1];
  // A byte write goes to the cell's low byte at even addresses, its high
  // byte at odd ones.
  wire write_low = in_ram && (write_cell || (write_byte && !addr[0]));
  wire write_high = in_ram && (write_cell || (write_byte && addr[0]));

  always @(posedge clk) begin
    if (write_low) ram[ram_cell][7:0] <= wdata[7:0];
    if (write_high) ram[ram_cell][15:8] <= wdata[15:8];
    ram_out <= ram[ram_cell];
  end

  // ---------------------------------------------------------------------
  // The help text: 2048 cells, read only
  // ---------------------------------------------------------------------

  reg [15:0] help [0:2047];
  initial $readmemh("help.hex", help);

  reg [15:0] help_out = 16'd0;
  always @(posedge clk) help_out <= help[addr[11:1]];

  // ---------------------------------------------------------------------
  // The serial port
  // ---------------------------------------------------------------------

  wire tx_ready;          // 1: the transmitter can take a byte.
  wire [7:0] rx_data;     // The last byte received.
  wire rx_valid;          // 1 for one cycle when a byte arrives.

  // A byte the CPU wrote waits here until the transmitter takes it.
  reg tx_waiting = 1'b0;
  reg [7:0] tx_byte = 8'd0;

  uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) sender (
    .clk(clk),
    .data(tx_byte), .valid(tx_waiting), .ready(tx_ready), .tx(uart_tx)
  );

  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) receiver (
    .clk(clk),
    .rx(uart_rx), .data(rx_data), .valid(rx_valid), .error()
  );

  // 1 while a byte is waiting or being sent.
  wire tx_busy = tx_waiting || !tx_ready;

  always @(posedge clk) begin
    if (io_write && addr[11:0] == 12'h000) begin
      tx_waiting <= 1'b1;
      tx_byte <= wdata[7:0];
    end else if (tx_waiting && tx_ready) begin
      tx_waiting <= 1'b0;
    end
  end

  // The bytes you type wait in a queue of 256 until the CPU reads them, so
  // nothing is lost while it's busy (pasting a page of code, say). rx_in is
  // where the next byte goes, rx_out the next one to read; the queue is
  // empty when they're equal. A byte that arrives when it's full is lost.
  reg [7:0] rx_queue [0:255];
  reg [7:0] rx_in = 8'd0;
  reg [7:0] rx_out = 8'd0;
  reg [7:0] rx_next = 8'd0;     // The byte at rx_out, read from the queue.
  wire rx_any = (rx_in != rx_out);

  // Ctrl-C (byte 3) doesn't go in the queue: it stops the CPU, which starts
  // over at once, whatever it was doing.
  assign ctrl_c = rx_valid && rx_data == 8'd3;

  always @(posedge clk) begin
    if (rx_valid && !ctrl_c && rx_in + 8'd1 != rx_out) begin
      rx_queue[rx_in] <= rx_data;
      rx_in <= rx_in + 8'd1;
    end
    rx_next <= rx_queue[rx_out];
    if (io_read && addr[11:0] == 12'h000 && rx_any) rx_out <= rx_out + 8'd1;
  end

  // ---------------------------------------------------------------------
  // The LED
  // ---------------------------------------------------------------------

  reg [2:0] led = 3'd0;   // bit 2 red, bit 1 green, bit 0 blue.

  always @(posedge clk) begin
    if (io_write && addr[11:0] == 12'h010) led <= wdata[2:0];
  end

  wire red_on = led[2];
  wire green_on = led[1];
  wire blue_on = led[0];

  // The RGB LED is on the FPGA's RGB LED driver pads, which can only be
  // driven through SB_RGBA_DRV, the iCE40 UltraPlus's LED driver cell. It
  // pulls a pad low (lighting its color) while its PWM input is 1, and leaves
  // it off while it's 0.
`ifdef SYNTHESIZE
  // The driver's pads: green on RGB0, blue on RGB1, red on RGB2.
  SB_RGBA_DRV #(
    .CURRENT_MODE("0b1"),          // Half current mode
    .RGB0_CURRENT("0b000001"),     // The lowest current, bright enough
    .RGB1_CURRENT("0b000001"),
    .RGB2_CURRENT("0b000001")
  ) rgb_driver (
    .CURREN(1'b1),                 // Turn the driver's current source on
    .RGBLEDEN(1'b1),               // Turn the three LED outputs on
    .RGB0PWM(green_on),
    .RGB1PWM(blue_on),
    .RGB2PWM(red_on),
    .RGB0(rgb_led[1]),
    .RGB1(rgb_led[2]),
    .RGB2(rgb_led[0])
  );
`else
  // Simulation only: the simulator has no model of SB_RGBA_DRV, so these
  // lines give the pads the levels the driver gives them: 0 (lit) while a
  // color's input is 1, else 1 (off).
  assign rgb_led[0] = !red_on;
  assign rgb_led[1] = !green_on;
  assign rgb_led[2] = !blue_on;
`endif

  // ---------------------------------------------------------------------
  // The flash memory
  // ---------------------------------------------------------------------

  reg flash_select = 1'b0;      // 1: the flash is selected.
  wire flash_busy;              // 1 while a byte is being sent.
  wire [7:0] flash_byte;        // The last byte that came back.

  always @(posedge clk) begin
    if (io_write && addr[11:0] == 12'h022) flash_select <= wdata[0];
  end

  spi flash (
    .clk(clk),
    .start(io_write && addr[11:0] == 12'h020), .tx_byte(wdata[7:0]),
    .rx_byte(flash_byte), .busy(flash_busy), .select(flash_select),
    .cs_n(flash_cs_n), .sck(flash_sck), .mosi(flash_mosi), .miso(flash_miso)
  );


  // ---------------------------------------------------------------------
  // The millisecond counter
  // ---------------------------------------------------------------------

  localparam [31:0] MS_LAST = CYCLES_PER_MS - 1;  // The millisecond's last cycle.

  reg [13:0] ms_cycles = 14'd0;  // Clock cycles into the current millisecond.
  reg [15:0] ms = 16'd0;         // Milliseconds since the start.

  always @(posedge clk) begin
    if (ms_cycles == MS_LAST[13:0]) begin
      ms_cycles <= 14'd0;
      ms <= ms + 16'd1;
    end else begin
      ms_cycles <= ms_cycles + 14'd1;
    end
  end

  // ---------------------------------------------------------------------
  // Reads: the value at addr arrives in rdata one cycle later
  // ---------------------------------------------------------------------

  reg [15:0] io_out = 16'd0;
  always @(posedge clk) begin
    case (addr[11:0])
      12'h000: io_out <= {8'd0, rx_next};
      12'h002: io_out <= {14'd0, tx_busy, rx_any};
      12'h010: io_out <= {13'd0, led};
      12'h020: io_out <= {8'd0, flash_byte};
      12'h022: io_out <= {1'b1, 13'd0, flash_busy, flash_select};
      12'h030: io_out <= ms;
      default: io_out <= 16'd0;
    endcase
  end

  // Which part the last address was in, to pick its value.
  localparam PART_RAM = 2'd0, PART_HELP = 2'd1, PART_IO = 2'd2;
  reg [1:0] last_part = PART_RAM;
  always @(posedge clk) begin
    last_part <= in_ram ? PART_RAM : in_io ? PART_IO : PART_HELP;
  end

  assign rdata = (last_part == PART_IO) ? io_out
               : (last_part == PART_HELP) ? help_out
               : ram_out;

endmodule
