// Testbench for Forth on the pico2-ice. It plays the computer's part over
// the serial port: it types lines and checks what Forth answers. It checks
// that:
//   - the greeting comes on the first Enter;
//   - numbers and words work, and new words can be made;
//   - LED! lights the LED;
//   - an unknown word gets "?", and HELP explains a word;
//   - Ctrl-C stops a word that runs forever;
//   - SAVE writes your words to the flash, and a board that starts with
//     that flash loads them;
//   - EMPTY forgets them.
//
// The flash memory is a model at the end of this file. To see loading at
// the start, a second board starts after the first has saved, with the
// same flash.
//
// To keep the run short, it uses a fast baud rate (1 Mbit/s, so a bit is 12
// clock cycles). Run Tests checks it; Simulate shows the signals.

`timescale 1ns / 1ps

// Reports an error, with both values, when actual_val isn't expected_val.
`define EXPECT_EQ(actual_val, expected_val) if ((actual_val) !== (expected_val)) $error("expected %h, got %h", (expected_val), (actual_val));

module main_tb;

  localparam CYCLES_PER_BIT = 12;   // 12 MHz / 1 Mbit/s.
  localparam MAX_TEXT = 80;         // The longest text a check compares.

  reg clk = 1'b0;
  reg uart_rx = 1'b1;   // The computer's TX line, idle high.

  // The first board runs from the start. The second one's clock starts only
  // when second_on is 1, after the first has saved its words: it then starts
  // like a board that's just been powered up, with the first one's flash.
  reg second_on = 1'b0;
  wire second_clk = clk & second_on;

  wire tx1, tx2;
  wire [2:0] led1, led2;
  wire cs_n1, sck1, mosi1, cs_n2, sck2, mosi2;
  wire miso;

  main #(.CLK_HZ(12_000_000), .BAUD(1_000_000), .CYCLES_PER_MS(12)) board1 (
    .clk(clk), .uart_tx(tx1), .uart_rx(uart_rx), .rgb_led(led1),
    .flash_cs_n(cs_n1), .flash_sck(sck1), .flash_mosi(mosi1),
    .flash_miso(miso)
  );

  main #(.CLK_HZ(12_000_000), .BAUD(1_000_000), .CYCLES_PER_MS(12)) board2 (
    .clk(second_clk), .uart_tx(tx2), .uart_rx(uart_rx), .rgb_led(led2),
    .flash_cs_n(cs_n2), .flash_sck(sck2), .flash_mosi(mosi2),
    .flash_miso(miso)
  );

  // The computer talks to one board at a time, and the flash listens to the
  // board that runs.
  wire uart_tx = second_on ? tx2 : tx1;
  wire [2:0] rgb_led = second_on ? led2 : led1;

  flash_model flash (
    .cs_n(second_on ? cs_n2 : cs_n1), .sck(second_on ? sck2 : sck1),
    .mosi(second_on ? mosi2 : mosi1), .miso(miso)
  );

  // The board's 12 MHz clock, and a count of its cycles.
  always #41.667 clk = ~clk;
  integer cycle = 0;
  always @(posedge clk) cycle = cycle + 1;

  // A run that takes too long has hung: stop it.
  initial begin
    #500_000_000;
    $error("timed out");
    $finish;
  end

  // ---------------------------------------------------------------------
  // What the board sends: every character, in order, in received[]
  // ---------------------------------------------------------------------

  reg [7:0] received [0:16383];
  integer received_count = 0;
  integer checked = 0;      // How many of them the checks have looked at.

  // Reads each character as the computer would: waits for the start bit,
  // then reads each bit in its middle.
  reg [7:0] c = 8'd0;
  integer bit_i = 0;
  always begin
    @(negedge uart_tx);
    repeat (CYCLES_PER_BIT / 2) @(posedge clk);
    `EXPECT_EQ(uart_tx, 1'b0)  // Start bit.
    for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
      repeat (CYCLES_PER_BIT) @(posedge clk);
      c[bit_i] = uart_tx;        // Data bits, least significant first.
    end
    repeat (CYCLES_PER_BIT) @(posedge clk);
    `EXPECT_EQ(uart_tx, 1'b1)  // Stop bit.
    received[received_count] = c;
    received_count = received_count + 1;
  end

  // The length of a text in a reg: its characters are at the right, with
  // zeros at the left.
  function integer text_length(input [8*MAX_TEXT-1:0] text);
    integer i;
    begin
      text_length = 0;
      for (i = 0; i < MAX_TEXT; i = i + 1)
        if (text[8*i +: 8] != 8'd0) text_length = i + 1;
    end
  endfunction

  // Waits for the board's next characters and checks they're text.
  task expect_text(input [8*MAX_TEXT-1:0] text);
    integer length;
    integer i;
    reg [8*MAX_TEXT-1:0] got;
    begin
      length = text_length(text);
      wait (received_count >= checked + length);
      got = 0;
      for (i = 0; i < length; i = i + 1)
        got = {got[8*MAX_TEXT-9:0], received[checked + i]};
      if (got !== text) $error("expected \"%0s\", got \"%0s\"", text, got);
      checked = checked + length;
    end
  endtask

  // ---------------------------------------------------------------------
  // What the computer types
  // ---------------------------------------------------------------------

  // Types one character: start bit, 8 data bits (least significant first),
  // stop bit.
  task type_char(input [7:0] ch);
    integer i;
    begin
      uart_rx = 1'b0;
      repeat (CYCLES_PER_BIT) @(posedge clk);
      for (i = 0; i < 8; i = i + 1) begin
        uart_rx = ch[i];
        repeat (CYCLES_PER_BIT) @(posedge clk);
      end
      uart_rx = 1'b1;
      repeat (CYCLES_PER_BIT) @(posedge clk);
    end
  endtask

  // Types a line and Enter, then checks that the line is echoed and what
  // comes after it: answer.
  task run_line(input [8*MAX_TEXT-1:0] line, input [8*MAX_TEXT-1:0] answer);
    integer i;
    begin
      for (i = text_length(line) - 1; i >= 0; i = i - 1)
        type_char(line[8*i +: 8]);
      type_char(8'd13);
      expect_text(line);
      expect_text(answer);
    end
  endtask

  // ---------------------------------------------------------------------
  // The checks
  // ---------------------------------------------------------------------

  initial begin
    $dumpvars(0, main_tb);

    repeat (100) @(posedge clk);
    `EXPECT_EQ(received_count, 0)   // Quiet until the first Enter.
    `EXPECT_EQ(rgb_led, 3'b111)     // The LED is off.

    // The greeting comes on the first Enter.
    type_char(8'd13);
    expect_text("\015\012Forth on the pico2-ice. Type HELP for help.\015\012");
    expect_text("ok\015\012");

    // An empty line: ok at the start of the line.
    type_char(8'd13);
    expect_text("ok\015\012");

    // Numbers and words.
    run_line("2 3 + .", " 5 ok\015\012");
    run_line("7 -3 * .  100 7 / .  100 7 MOD .", " -21 14 2 ok\015\012");
    run_line("255 HEX . DECIMAL", " FF ok\015\012");

    // A new word, with its stack comment as its help.
    run_line(": SQUARE ( n -- n*n )  DUP * ;", " ok\015\012");
    run_line("12 SQUARE .", " 144 ok\015\012");
    run_line("HELP square", " \015\012SQUARE ( n -- n*n )\015\012ok\015\012");
    run_line(": TWICE", " compiled\015\012");
    run_line("  2 * ;  21 TWICE .", " 42 ok\015\012");

    // A system word's help.
    run_line("HELP DUP", " \015\012DUP ( n -- n n ) copies the top value\015\012ok\015\012");

    // LED!: 4 lights red, which is lit when its pad is 0.
    run_line("4 LED!", " ok\015\012");
    `EXPECT_EQ(rgb_led, 3'b110)

    // A loop.
    run_line(": COUNT-UP  5 0 DO I . LOOP ;  COUNT-UP", " 0 1 2 3 4 ok\015\012");

    // An unknown word, as typed, then the stack is cleared.
    run_line("1 2 Oops", " Oops ?\015\012");
    run_line("DEPTH .", " 0 ok\015\012");

    // Ctrl-C stops a word that runs forever.
    run_line(": FOREVER  BEGIN AGAIN ;", " ok\015\012");
    run_line("FOREVER", " ");
    repeat (1000) @(posedge clk);
    type_char(8'd3);
    expect_text("\015\012stopped\015\012");
    run_line("3 SQUARE .", " 9 ok\015\012");

    // SAVE writes the words to the flash.
    run_line("SAVE", " saved ok\015\012");

    // A board that starts with that flash loads them.
    second_on = 1'b1;
    checked = received_count;
    repeat (2000) @(posedge clk);
    type_char(8'd13);
    expect_text("\015\012Forth on the pico2-ice. Type HELP for help.\015\012");
    expect_text("Saved words loaded: 4 \015\012ok\015\012");
    run_line("5 SQUARE TWICE .", " 50 ok\015\012");

    // EMPTY forgets them, and erases the flash.
    run_line("EMPTY", " erased ok\015\012");
    run_line("5 SQUARE", " SQUARE ?\015\012");
    `EXPECT_EQ(flash.mem[0], 8'hFF)

    // Add your own checks here.

    $display("End of simulation");
    $finish;
  end

endmodule

// A model of the board's SPI flash memory (a W25Q-style chip), only as much
// as Forth uses: wake up (AB), read status (05), write enable (06), erase a
// 4 KB sector (20), program a page (02) and read (03). It holds 8 KB from
// address 100000 (hex), where Forth saves, and reports an error for anything
// else. It starts asleep, as the flash may be once the FPGA has loaded its
// design, so Forth must wake it first.
module flash_model (
  input cs_n,
  input sck,
  input mosi,
  output reg miso = 1'b0
);

  localparam BASE = 24'h100000;
  localparam SIZE = 8192;

  reg [7:0] mem [0:SIZE-1];
  integer i;
  initial for (i = 0; i < SIZE; i = i + 1) mem[i] = 8'hFF;

  reg awake = 1'b0;         // 0 until the wake-up command.
  reg write_enabled = 1'b0; // 1 after write enable, until the next change.
  reg [7:0] in_byte = 8'd0; // The byte coming in.
  reg [7:0] out_byte = 8'd0; // The byte going out, its next bit on top.
  reg [7:0] command = 8'd0;
  reg [23:0] address = 24'd0;
  integer bits = 0;         // Bits of the current byte so far.
  integer bytes = 0;        // Bytes since the chip was selected.

  // The offset of an address in mem, with an error if it's outside.
  function integer offset(input [23:0] a);
    begin
      if (a < BASE || a >= BASE + SIZE) begin
        $error("flash address %h is outside the model", a);
        offset = 0;
      end else begin
        offset = {8'd0, a - BASE};
      end
    end
  endfunction

  always @(negedge cs_n) begin
    bits = 0;
    bytes = 0;
    out_byte = 8'd0;
  end

  // A bit comes in as sck rises.
  always @(posedge sck) if (!cs_n) begin
    in_byte = {in_byte[6:0], mosi};
    bits = bits + 1;
    if (bits == 8) begin
      bits = 0;
      bytes = bytes + 1;
      if (bytes == 1) begin
        command = in_byte;
        if (!awake && command != 8'hAB)
          $error("flash command %h while the flash is asleep", command);
        if (command == 8'h05) out_byte = 8'h00;   // Never busy.
      end else if (bytes <= 4) begin
        address = {address[15:0], in_byte};
        if (bytes == 4 && command == 8'h03) out_byte = mem[offset(address)];
      end else begin
        case (command)
          8'h03: begin
            address = address + 24'd1;
            out_byte = mem[offset(address)];
          end
          8'h02: begin
            if (!write_enabled) $error("flash program without write enable");
            // Programming only clears bits; the address wraps in its page.
            mem[offset(address)] = mem[offset(address)] & in_byte;
            address[7:0] = address[7:0] + 8'd1;
          end
          8'h05: out_byte = 8'h00;
          default: ;
        endcase
      end
    end
  end

  // A bit goes out as sck falls.
  always @(negedge sck) if (!cs_n) begin
    miso = out_byte[7];
    out_byte = {out_byte[6:0], 1'b0};
  end

  // A command takes effect when the chip is deselected.
  always @(posedge cs_n) if (bytes > 0) begin
    case (command)
      8'hAB: awake = 1'b1;
      8'h06: write_enabled = 1'b1;
      8'h02: write_enabled = 1'b0;
      8'h20: begin
        if (!write_enabled) $error("flash erase without write enable");
        else for (i = 0; i < 4096; i = i + 1)
          mem[offset({address[23:12], 12'd0}) + i] = 8'hFF;
        write_enabled = 1'b0;
      end
      default: ;
    endcase
  end

endmodule
