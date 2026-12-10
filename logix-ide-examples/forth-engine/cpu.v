// cpu: a small 16-bit stack CPU, made to run Forth.
//
// A stack CPU keeps its working values on a stack instead of in named
// registers. Most of its instructions are Forth's own basic words (DUP, +,
// @, call, return...), so Forth code turns into machine code almost word for
// word. It's similar in spirit to the J1 CPU, written from scratch for this
// example.
//
// What's inside:
//   - The data stack: T (its top) in a register, the rest in a stack of 16
//     entries, whose top is N (the second value).
//   - The return stack, 32 entries: return addresses of calls, and values
//     Forth parks there (>R, R>, DO loops). R is its top.
//   - pc, the address of the next instruction, counted in 16-bit cells.
//
// Memory and I/O are one bus of byte addresses (main.v says what's where).
// Each instruction takes two clock cycles: FETCH reads it from memory, EXEC
// runs it. A read from memory (@ and C@) takes a third, LOAD, to wait for the
// value. At 12 MHz that's about 6 million instructions a second.
//
// The instructions, 16 bits each:
//
//   1vvv vvvv vvvv vvvv  Literal: pushes v (0 to 32767).
//   000a aaaa aaaa aaaa  Jump to cell a.
//   001a aaaa aaaa aaaa  Jump to cell a if T is 0 (and drop T either way).
//   010a aaaa aaaa aaaa  Call cell a: push the return address, then jump.
//   011r oooo onmm rrdd  ALU: one basic operation, with these fields:
//        r (bit 12)      Return: also jump to the address on the return stack.
//        ooooo (11:7)    The operation: what T becomes (the OP_ list below).
//        n (bit 6)       Copy the old T into N (the stack's top).
//        mm (5:4)        Memory write: 01 writes N to the cell at T, 10 the
//                        byte; 00 nothing.
//        rr (3:2)        Return stack change: 00 none, 01 push T, 11 pop, 10
//                        pop two.
//        dd (1:0)        Data stack change: 00 none, 01 push, 11 pop, 10 pop
//                        two.
//
// The return stack holds byte addresses, so code can read the data that
// follows a call (Forth's strings in ." do that).

module cpu (
  input clk,
  input restart,            // 1 for one cycle: empty the stacks, go to cell 1.
  // The memory and I/O bus. The address is valid for one cycle; a read's
  // value arrives in rdata in the next cycle.
  output [15:0] addr,       // Byte address.
  output [15:0] wdata,      // Value to write.
  output write_cell,        // 1: write wdata to the cell at addr.
  output write_byte,        // 1: write wdata's low byte to the byte at addr.
  output read,              // 1: a data read (not an instruction fetch).
  input [15:0] rdata        // The value read: a whole cell, even for bytes.
);

  // The operations: what T becomes.
  localparam OP_T       = 5'd0;   // T            (no change)
  localparam OP_N       = 5'd1;   // N
  localparam OP_ADD     = 5'd2;   // N + T
  localparam OP_SUB     = 5'd3;   // N - T
  localparam OP_AND     = 5'd4;   // N AND T
  localparam OP_OR      = 5'd5;   // N OR T
  localparam OP_XOR     = 5'd6;   // N XOR T
  localparam OP_INVERT  = 5'd7;   // NOT T
  localparam OP_EQUAL   = 5'd8;   // N = T   (true is -1, all bits 1)
  localparam OP_LESS    = 5'd9;   // N < T   (signed)
  localparam OP_ULESS   = 5'd10;  // N < T   (unsigned)
  localparam OP_ZERO    = 5'd11;  // T = 0
  localparam OP_SHL     = 5'd12;  // T * 2   (shift left)
  localparam OP_SHR     = 5'd13;  // T / 2   (shift right, keeping the sign)
  localparam OP_R       = 5'd14;  // R, the return stack's top
  localparam OP_FETCH   = 5'd15;  // the cell at T     (takes the LOAD cycle)
  localparam OP_CFETCH  = 5'd16;  // the byte at T     (takes the LOAD cycle)
  localparam OP_NN      = 5'd17;  // the value under N (for ! and C!)
  localparam OP_DEPTH   = 5'd18;  // how many values were under T

  // The CPU's steps.
  localparam FETCH = 2'd0;  // Reading the instruction at pc.
  localparam EXEC  = 2'd1;  // Running it.
  localparam LOAD  = 2'd2;  // A memory read: running it with the value read.

  reg [1:0] step = FETCH;
  reg [12:0] pc = 13'd0;        // Starts at cell 0, where the image starts.
  reg [15:0] T = 16'd0;         // The data stack's top.
  reg [15:0] insn = 16'd0;      // The instruction, kept for LOAD.

  // ---------------------------------------------------------------------
  // Decoding the instruction
  // ---------------------------------------------------------------------

  // In EXEC the instruction is arriving from memory (rdata); LOAD uses the
  // copy kept in insn, since rdata then holds the value read.
  wire [15:0] ir = (step == EXEC) ? rdata : insn;

  wire is_literal = ir[15];
  wire [2:0] kind = ir[15:13];
  wire is_jump    = (kind == 3'b000);
  wire is_jump0   = (kind == 3'b001);
  wire is_call    = (kind == 3'b010);
  wire is_alu     = (kind == 3'b011);
  wire [12:0] target = ir[12:0];

  wire alu_return = ir[12];
  wire [4:0] op = ir[11:7];
  wire t_to_n = ir[6];
  wire [1:0] mem_write = ir[5:4];
  wire [1:0] r_change = ir[3:2];
  wire [1:0] d_change = ir[1:0];

  wire reads_memory = is_alu && (op == OP_FETCH || op == OP_CFETCH);

  // ---------------------------------------------------------------------
  // The two stacks
  // ---------------------------------------------------------------------

  wire [15:0] N;              // The data stack's top (the second value).
  wire [15:0] NN;             // The value under it.
  wire [15:0] R;              // The return stack's top.
  wire [5:0] d_count;         // How many values are in the data stack.

  // What each instruction does to the stacks, worked out below.
  reg [1:0] d_move;           // 01 push, 11 pop, 10 pop two, 00 none.
  reg d_replace;              // With no move: replace N by d_value.
  reg [15:0] d_value;         // What a push or a replace writes.
  reg [1:0] r_move;
  reg [15:0] r_value;

  // The stacks change only when an instruction finishes.
  wire finish = (step == EXEC && !reads_memory) || step == LOAD;

  stack #(.DEPTH(16)) data_stack (
    .clk(clk), .clear(restart), .enable(finish),
    .move(d_move), .replace(d_replace), .value(d_value),
    .top(N), .second(NN), .count(d_count)
  );

  stack #(.DEPTH(32)) return_stack (
    .clk(clk), .clear(restart), .enable(finish),
    .move(r_move), .replace(1'b0), .value(r_value),
    .top(R), .second(), .count()
  );

  // ---------------------------------------------------------------------
  // The ALU: the new value of T
  // ---------------------------------------------------------------------

  // A read's value, from the cell read: for C@ the byte T points to (the
  // low byte at even addresses, the high byte at odd ones).
  wire [15:0] loaded = (op == OP_CFETCH)
    ? {8'd0, T[0] ? rdata[15:8] : rdata[7:0]}
    : rdata;

  reg [15:0] alu;
  always @(*) begin
    case (op)
      OP_T:      alu = T;
      OP_N:      alu = N;
      OP_ADD:    alu = N + T;
      OP_SUB:    alu = N - T;
      OP_AND:    alu = N & T;
      OP_OR:     alu = N | T;
      OP_XOR:    alu = N ^ T;
      OP_INVERT: alu = ~T;
      OP_EQUAL:  alu = {16{N == T}};
      OP_LESS:   alu = {16{$signed(N) < $signed(T)}};
      OP_ULESS:  alu = {16{N < T}};
      OP_ZERO:   alu = {16{T == 16'd0}};
      OP_SHL:    alu = {T[14:0], 1'b0};
      OP_SHR:    alu = {T[15], T[15:1]};
      OP_R:      alu = R;
      OP_FETCH:  alu = loaded;
      OP_CFETCH: alu = loaded;
      OP_NN:     alu = NN;
      OP_DEPTH:  alu = {10'd0, d_count};
      default:   alu = T;
    endcase
  end

  // ---------------------------------------------------------------------
  // What each kind of instruction does
  // ---------------------------------------------------------------------

  // The address of the next instruction, in cells.
  wire [12:0] next_pc = pc + 13'd1;

  reg [15:0] new_T;
  reg [12:0] new_pc;
  always @(*) begin
    new_T = T;
    new_pc = next_pc;
    d_move = 2'b00;
    d_replace = 1'b0;
    d_value = T;
    r_move = 2'b00;
    r_value = T;

    if (is_literal) begin
      // Push the value: the old T goes onto the stack.
      new_T = {1'b0, ir[14:0]};
      d_move = 2'b01;
    end else if (is_jump) begin
      new_pc = target;
    end else if (is_jump0) begin
      // Jump if T is 0; T is used up either way.
      if (T == 16'd0) new_pc = target;
      new_T = N;
      d_move = 2'b11;
    end else if (is_call) begin
      // Save where to come back to, as a byte address.
      new_pc = target;
      r_move = 2'b01;
      r_value = {2'b00, next_pc, 1'b0};
    end else begin
      // ALU instruction.
      new_T = alu;
      d_move = d_change;
      d_replace = t_to_n && d_change == 2'b00;
      r_move = r_change;
      if (alu_return) new_pc = R[13:1];
    end
  end

  // ---------------------------------------------------------------------
  // The bus
  // ---------------------------------------------------------------------

  // FETCH reads the instruction at pc; EXEC and LOAD work on T's address.
  assign addr = (step == FETCH) ? {2'b00, pc, 1'b0} : T;
  assign wdata = (mem_write == 2'b10) ? {N[7:0], N[7:0]} : N;
  assign write_cell = (step == EXEC) && is_alu && mem_write == 2'b01;
  assign write_byte = (step == EXEC) && is_alu && mem_write == 2'b10;
  assign read = (step == EXEC) && reads_memory;

  // ---------------------------------------------------------------------
  // The steps
  // ---------------------------------------------------------------------

  always @(posedge clk) begin
    if (restart) begin
      // Start over at cell 1, which jumps to the code that handles a break.
      pc <= 13'd1;
      step <= FETCH;
    end else case (step)
      FETCH: begin
        step <= EXEC;
      end
      EXEC: begin
        insn <= rdata;
        if (reads_memory) begin
          step <= LOAD;
        end else begin
          T <= new_T;
          pc <= new_pc;
          step <= FETCH;
        end
      end
      LOAD: begin
        T <= new_T;
        pc <= new_pc;
        step <= FETCH;
      end
      default: step <= FETCH;
    endcase
  end

endmodule

// stack: a stack of 16-bit values, DEPTH entries deep, made of registers
// that shift down on a push and up on a pop. Its top is always ready to
// read, with no clock cycle to wait.
//
// Pushing onto a full stack loses its bottom value; popping an empty one
// gives 0. Forth programs that do that are wrong anyway, and the CPU keeps
// running.

module stack #(
  parameter DEPTH = 16      // How many values it holds: 32 at most.
) (
  input clk,
  input clear,              // 1: empty the stack (count back to 0).
  input enable,             // 1: make the change below at this clock edge.
  input [1:0] move,         // 01 push value, 11 pop, 10 pop two, 00 none.
  input replace,            // With move 00: replace the top by value.
  input [15:0] value,       // The value to push, or to put in place of the top.
  output [15:0] top,        // The top value.
  output [15:0] second,     // The value under it.
  output reg [5:0] count = 6'd0   // How many values are in the stack.
);

  // All the entries in one row of bits, the top in the lowest 16. Every
  // entry starts at 0.
  localparam BITS = 16 * DEPTH;
  reg [BITS-1:0] s = {BITS{1'b0}};

  assign top = s[15:0];
  assign second = s[31:16];

  always @(posedge clk) begin
    if (clear) begin
      count <= 6'd0;
    end else if (enable) begin
      case (move)
        2'b01: begin  // Push: everything moves down one.
          s <= {s[BITS-17:0], value};
          if (count != DEPTH) count <= count + 6'd1;
        end
        2'b11: begin  // Pop: everything moves up one.
          s <= {16'd0, s[BITS-1:16]};
          if (count != 6'd0) count <= count - 6'd1;
        end
        2'b10: begin  // Pop two: everything moves up two.
          s <= {32'd0, s[BITS-1:32]};
          count <= (count > 6'd1) ? count - 6'd2 : 6'd0;
        end
        default: begin
          if (replace) s[15:0] <= value;
        end
      endcase
    end
  end

endmodule
