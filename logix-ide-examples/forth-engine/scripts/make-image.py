#!/usr/bin/env python3
"""make-image.py: makes the Forth system's memory image from forth.fs.

The FPGA's RAM starts with this image, so the Forth system is there from the
moment the board starts. This script reads forth.fs, the Forth system's
source, compiles it into the CPU's instructions (cpu.v says what they are)
and writes two files the design loads with $readmemh:

  ../forth.hex   The RAM: 4096 cells of 16 bits, one per line, in hex.
  ../help.hex    The help text: 2048 cells, the text HELP prints.

Run it after changing forth.fs:

  python3 scripts/make-image.py

It uses only Python's standard library.

forth.fs is written in a few kinds of lines, read one definition at a time:

  help-text ... end-help-text   The lines HELP prints on its own.
  : NAME help text              A word made of other words, with its help
    body ... ;                  text; its body is on the lines after it.
  :: NAME body ... ;            An internal word: no name in the dictionary,
                                so only the system's own words use it.
  code NAME help text           A word that is one CPU instruction, written
    mnemonics ;                 as the instruction's parts (below).
  code:: NAME mnemonics ;       The same, internal.
  const NAME n                  A number with a name.
  var NAME                      A cell of memory with a name, starting at 0.
  buffer NAME n                 n bytes of memory with a name.
  immediate, compile-only       After a word's ";": it runs while compiling,
                                or it works only inside a definition.
  set NAME value                At the end, puts a value in a var: here (the
                                end of the image), latest (the newest named
                                word), kernel-id (a checksum of the image) or
                                a number.

\\ starts a comment to the end of the line, and ( ... ) is a comment.

A code word's instruction is one operation and any of these changes:

  Operations: T N T+N N-T T&N T|N T^N ~T N=T N<T Nu<T T=0 T2* T2/ R [T] c[T]
              NN depth
  Changes:    T->N (copy T into N), N->[T] (write N to the cell at T),
              N->c[T] (the byte), d+1 d-1 d-2 (data stack: push, pop, pop
              two), r+1 r-1 r-2 (the same for the return stack)
"""

import os
import sys

HERE_DIR = os.path.dirname(os.path.abspath(__file__))
SOURCE = os.path.join(HERE_DIR, "forth.fs")
RAM_HEX = os.path.join(HERE_DIR, "..", "forth.hex")
HELP_HEX = os.path.join(HERE_DIR, "..", "help.hex")

RAM_BYTES = 8192        # 4096 cells.
HELP_BYTES = 4096       # 2048 cells.
HELP_BASE = 0x8000      # Where the help text is in the CPU's addresses.
IMAGE_LIMIT = 0x1F00    # The typed line starts here, so the image ends below.

# Instruction parts (cpu.v).
LIT = 0x8000
JUMP = 0x0000
JUMP0 = 0x2000
CALL = 0x4000
ALU = 0x6000
RETURN = 0x1000
EXIT = 0x700C           # ALU, return, pop the return stack.
INVERT = 0x6380         # ALU, ~T.
UNLOOP = 0x6008         # ALU, pop two from the return stack.

OPS = {
    "T": 0, "N": 1, "T+N": 2, "N-T": 3, "T&N": 4, "T|N": 5, "T^N": 6,
    "~T": 7, "N=T": 8, "N<T": 9, "Nu<T": 10, "T=0": 11, "T2*": 12, "T2/": 13,
    "R": 14, "[T]": 15, "c[T]": 16, "NN": 17, "depth": 18,
}
CHANGES = {
    "T->N": 0x40, "N->[T]": 0x10, "N->c[T]": 0x20,
    "d+1": 0x01, "d-1": 0x03, "d-2": 0x02,
    "r+1": 0x04, "r-1": 0x0C, "r-2": 0x08,
}

FLAG_IMMEDIATE = 128
FLAG_COMPILE_ONLY = 64


class Error(Exception):
    pass


class Token:
    def __init__(self, line, start, end, text):
        self.line = line        # 1-based line number.
        self.start = start      # Column where it starts and ends.
        self.end = end
        self.text = text


class Source:
    """forth.fs as a stream of words, which can also give raw text."""

    def __init__(self, path):
        with open(path, encoding="utf-8") as f:
            self.lines = f.read().split("\n")
        self.tokens = []
        for number, text in enumerate(self.lines, start=1):
            col = 0
            while col < len(text):
                if text[col].isspace():
                    col += 1
                    continue
                start = col
                while col < len(text) and not text[col].isspace():
                    col += 1
                self.tokens.append(Token(number, start, col, text[start:col]))
        self.pos = 0

    def error(self, line, message):
        return Error("forth.fs:%d: %s" % (line, message))

    def peek(self):
        return self.tokens[self.pos] if self.pos < len(self.tokens) else None

    def next(self, what="a word"):
        token = self.peek()
        if token is None:
            last = self.tokens[-1].line if self.tokens else 1
            raise self.error(last, "the file ends where %s should be" % what)
        self.pos += 1
        return token

    def skip_to(self, line, col):
        """Skips the words that start before column col of a line."""
        while self.pos < len(self.tokens):
            token = self.tokens[self.pos]
            if token.line < line or (token.line == line and token.start < col):
                self.pos += 1
            else:
                break

    def rest_of_line(self, token):
        """The text after a word, to the end of its line, which it uses up."""
        text = self.lines[token.line - 1][token.end:].strip()
        self.skip_to(token.line + 1, 0)
        return text

    def until_char(self, token, char, skip_one_space):
        """The text after a word up to a character on the same line."""
        line = self.lines[token.line - 1]
        start = token.end + (1 if skip_one_space else 0)
        end = line.find(char, start)
        if end < 0:
            raise self.error(token.line, "%s without its closing %s"
                             % (token.text, char))
        self.skip_to(token.line, end + 1)
        return line[start:end]

    def skip_to_end_of_line(self, token):
        self.skip_to(token.line + 1, 0)


def parse_number(text):
    """A number in forth.fs: decimal, $hex or negative; None if it isn't."""
    negative = text.startswith("-") and len(text) > 1
    digits = text[1:] if negative else text
    try:
        if digits.startswith("$"):
            value = int(digits[1:], 16)
        elif digits.isdigit():
            value = int(digits, 10)
        else:
            return None
    except ValueError:
        return None
    if negative:
        value = -value
    if value < -0x8000 or value > 0xFFFF:
        return None
    return value & 0xFFFF


class Image:
    def __init__(self):
        self.ram = bytearray(RAM_BYTES)
        self.here = 0
        self.help = bytearray()
        self.words = {}         # Name -> its definition (a dict).
        self.latest = 0         # The newest named word's header.
        self.last_header = None # The word immediate and compile-only change.
        self.fixups = []        # (cell address, name, kind, line).
        self.sets = []          # (var name, value, line).
        # What the compiler knows about the word it's compiling.
        self.last_kind = None   # What the last cell is: call, alu, lit, ...
        self.last_name = None   # For a call: the word called.
        self.targets = set()    # Addresses a branch goes to.

    # -- Memory ----------------------------------------------------------

    def check_room(self, size, line):
        if self.here + size > IMAGE_LIMIT:
            raise Error("forth.fs:%d: the image doesn't fit below $%04X"
                        % (line, IMAGE_LIMIT))

    def byte(self, value, line):
        self.check_room(1, line)
        self.ram[self.here] = value & 0xFF
        self.here += 1

    def align(self, line):
        if self.here & 1:
            self.byte(0, line)

    def cell(self, value, line, kind):
        self.align(line)
        self.check_room(2, line)
        self.ram[self.here] = value & 0xFF
        self.ram[self.here + 1] = (value >> 8) & 0xFF
        self.here += 2
        self.last_kind = kind
        self.last_name = None

    def get(self, address):
        return self.ram[address] | (self.ram[address + 1] << 8)

    def put(self, address, value):
        self.ram[address] = value & 0xFF
        self.ram[address + 1] = (value >> 8) & 0xFF

    def add_help(self, text):
        """Adds a null-terminated text to the help ROM; gives its address."""
        address = HELP_BASE + len(self.help)
        self.help += text.encode("ascii") + b"\0"
        return address

    # -- Names -----------------------------------------------------------

    def define(self, name, kind, line, **fields):
        key = name.upper()
        if key in self.words:
            raise Error("forth.fs:%d: %s is defined twice" % (line, name))
        word = {"kind": kind, "line": line, "name": key}
        word.update(fields)
        self.words[key] = word
        return word

    def header(self, name, help_text, line):
        """Writes a named word's header; its body comes right after it."""
        if len(name) > 31:
            raise Error("forth.fs:%d: %s: names have at most 31 characters"
                        % (line, name))
        self.align(line)
        address = self.here
        help_address = self.add_help(help_text) if help_text else 0
        self.cell(self.latest, line, "data")        # +0 link
        self.cell(0, line, "data")                  # +2 xt, set below
        self.cell(help_address, line, "data")       # +4 help
        self.byte(len(name), line)                  # +6 count and flags
        for char in name.upper():
            self.byte(ord(char), line)
        self.align(line)
        self.put(address + 2, self.here)
        self.latest = address
        self.last_header = address
        return address

    # -- Compiling -------------------------------------------------------

    def literal(self, value, line):
        value &= 0xFFFF
        if value & 0x8000:
            self.cell(LIT | (~value & 0x7FFF), line, "lit")
            self.cell(INVERT, line, "alu")
        else:
            self.cell(LIT | value, line, "lit")

    def call(self, name, xt, line):
        if xt is None:
            self.fixups.append((self.here, name, "call", line))
            self.cell(CALL, line, "call")
        else:
            self.cell(CALL | (xt >> 1), line, "call")
        self.last_name = name

    def mark(self):
        self.targets.add(self.here)

    def branch(self, base, line):
        """A branch whose target comes later; gives its address."""
        address = self.here
        self.cell(base, line, "branch")
        return address

    def resolve(self, address):
        """Points a branch at here."""
        self.put(address, self.get(address) | (self.here >> 1))
        self.mark()

    def end_definition(self, line):
        """Ends a word: its last instruction returns, or an EXIT does."""
        if self.here not in self.targets:
            last = self.here - 2
            if self.last_kind == "call":
                # A call that ends a word becomes a jump: the word it calls
                # returns straight to this one's caller.
                self.put(last, self.get(last) & ~CALL & 0xFFFF)
                for i, fixup in enumerate(self.fixups):
                    if fixup[0] == last:
                        self.fixups[i] = (last, fixup[1], "jump", fixup[3])
                self.last_kind = "branch"
                return
            if self.last_kind == "alu" and (self.get(last) & 0x100C) == 0:
                self.put(last, self.get(last) | 0x100C)
                self.last_kind = "exit"
                return
            if self.last_kind == "exit":
                return
        self.cell(EXIT, line, "exit")


def code_instruction(src, name, line):
    """Reads a code word's mnemonics up to ";", giving its instruction."""
    op = None
    flags = 0
    while True:
        token = src.next("the end of %s" % name)
        text = token.text
        if text == ";":
            break
        if text in OPS:
            if op is not None:
                raise src.error(token.line, "%s: one operation only" % name)
            op = OPS[text]
        elif text in CHANGES:
            flags |= CHANGES[text]
        else:
            raise src.error(token.line, "%s: unknown part %s" % (name, text))
    if op is None:
        raise src.error(line, "%s: no operation" % name)
    return ALU | (op << 7) | flags


def compile_body(src, image, word):
    """Compiles a colon word's body, up to its ";"."""
    control = []    # The open control structures: (kind, address).
    name = word["name"]

    def pop_control(expected, token):
        if not control or control[-1][0] not in expected:
            raise src.error(token.line, "%s without its %s"
                            % (token.text, " or ".join(sorted(expected))))
        return control.pop()

    while True:
        token = src.next("the end of %s (its ;)" % name)
        text = token.text
        key = text.upper()
        line = token.line

        if text == ";":
            if control:
                raise src.error(line, "%s: %s is never closed"
                                % (name, control[-1][0]))
            image.end_definition(line)
            return
        if text == "\\":
            src.skip_to_end_of_line(token)
            continue
        if text == "(":
            src.until_char(token, ")", False)
            continue
        if text == '."':
            string = src.until_char(token, '"', True)
            target = image.words.get("(.\")")
            image.call('(.")', target["xt"] if target else None, line)
            image.byte(len(string), line)
            for char in string:
                image.byte(ord(char), line)
            image.align(line)
            image.last_kind = "data"
            continue
        if key == "[CHAR]":
            char = src.next("a character")
            image.literal(ord(char.text[0]), line)
            continue
        if key == "[']":
            target_token = src.next("a word's name")
            target = image.words.get(target_token.text.upper())
            if target is None:
                image.fixups.append((image.here, target_token.text.upper(),
                                     "lit", line))
                image.cell(LIT, line, "lit")
            elif "xt" in target:
                image.literal(target["xt"], line)
            else:
                raise src.error(line, "['] %s: it has no code"
                                % target_token.text)
            continue
        if key == "IF":
            control.append(("IF", image.branch(JUMP0, line)))
            continue
        if key == "ELSE":
            _, orig = pop_control({"IF"}, token)
            control.append(("ELSE", image.branch(JUMP, line)))
            image.resolve(orig)
            continue
        if key == "THEN":
            _, orig = pop_control({"IF", "ELSE"}, token)
            image.resolve(orig)
            continue
        if key == "BEGIN":
            image.align(line)
            image.mark()
            control.append(("BEGIN", image.here))
            continue
        if key == "UNTIL":
            _, dest = pop_control({"BEGIN"}, token)
            image.cell(JUMP0 | (dest >> 1), line, "branch")
            continue
        if key == "AGAIN":
            _, dest = pop_control({"BEGIN"}, token)
            image.cell(JUMP | (dest >> 1), line, "branch")
            continue
        if key == "WHILE":
            if not control or control[-1][0] != "BEGIN":
                raise src.error(line, "WHILE without its BEGIN")
            control.append(("WHILE", image.branch(JUMP0, line)))
            continue
        if key == "REPEAT":
            _, orig = pop_control({"WHILE"}, token)
            _, dest = pop_control({"BEGIN"}, token)
            image.cell(JUMP | (dest >> 1), line, "branch")
            image.resolve(orig)
            continue
        if key == "DO":
            for part in ("SWAP", ">R", ">R"):
                image.cell(image.words[part]["insn"], line, "alu")
            image.mark()
            control.append(("DO", image.here))
            continue
        if key == "LOOP":
            _, dest = pop_control({"DO"}, token)
            image.cell(image.words["R>"]["insn"], line, "alu")
            image.literal(1, line)
            for part in ("+", "R@", "OVER", ">R", "="):
                image.cell(image.words[part]["insn"], line, "alu")
            image.cell(JUMP0 | (dest >> 1), line, "branch")
            image.cell(UNLOOP, line, "alu")
            continue
        if key == "EXIT":
            image.cell(EXIT, line, "exit")
            continue

        target = image.words.get(key)
        if target is not None:
            kind = target["kind"]
            if kind == "const":
                image.literal(target["value"], line)
            elif kind == "var":
                image.literal(target["address"], line)
            elif kind == "code":
                image.cell(target["insn"], line, "alu")
            else:
                image.call(key, target["xt"], line)
            continue
        value = parse_number(text)
        if value is not None:
            image.literal(value, line)
            continue
        # A word defined later: only colon words may be.
        image.call(key, None, line)


def build(src):
    image = Image()
    help_intro = None
    # Cells 0 and 1: where the CPU starts, and where Ctrl-C sends it.
    image.fixups.append((0, "COLD", "jump", 1))
    image.cell(JUMP, 1, "branch")
    image.fixups.append((2, "BREAK", "jump", 1))
    image.cell(JUMP, 1, "branch")

    while src.peek() is not None:
        token = src.next()
        text = token.text
        line = token.line

        if text == "\\":
            src.skip_to_end_of_line(token)
        elif text == "(":
            src.until_char(token, ")", False)
        elif text == "help-text":
            if help_intro is not None:
                raise src.error(line, "help-text twice")
            if image.help:
                raise src.error(line, "help-text must come first")
            lines = []
            number = line
            while True:
                if number >= len(src.lines):
                    raise src.error(line, "help-text without end-help-text")
                text_line = src.lines[number]
                number += 1
                if text_line.strip() == "end-help-text":
                    break
                lines.append(text_line.rstrip())
            help_intro = "\n".join(lines) + "\n"
            image.add_help(help_intro)
            src.skip_to(number + 1, 0)
        elif text in (":", "::"):
            visible = text == ":"
            name = src.next("a name").text.upper()
            help_text = src.rest_of_line(token) if visible else ""
            if visible:
                # rest_of_line gave the line after the name.
                line_text = src.lines[line - 1]
                after = line_text.split(None, 2)
                help_text = after[2].strip() if len(after) > 2 else ""
            image.align(line)
            if visible:
                image.header(name, help_text, line)
            word = image.define(name, "colon", line, xt=image.here,
                                visible=visible, header=image.last_header
                                if visible else None)
            image.targets = set()
            image.last_kind = None
            compile_body(src, image, word)
            word["end"] = image.here
        elif text in ("code", "code::"):
            visible = text == "code"
            name_token = src.next("a name")
            name = name_token.text.upper()
            help_text = ""
            if visible:
                help_text = src.rest_of_line(name_token)
            insn = code_instruction(src, name, line)
            image.align(line)
            if visible:
                image.header(name, help_text, line)
            xt = image.here
            if insn & 0x000C:
                # It changes the return stack, so it can't return itself.
                image.cell(insn, line, "alu")
                image.cell(EXIT, line, "exit")
            else:
                image.cell(insn | 0x100C, line, "exit")
            image.define(name, "code", line, insn=insn, xt=xt,
                         visible=visible)
        elif text == "const":
            name = src.next("a name").text.upper()
            value_token = src.next("a number")
            value = parse_number(value_token.text)
            if value is None:
                raise src.error(line, "const %s: not a number: %s"
                                % (name, value_token.text))
            image.define(name, "const", line, value=value)
        elif text == "var":
            name = src.next("a name").text.upper()
            image.align(line)
            image.define(name, "var", line, address=image.here)
            image.cell(0, line, "data")
        elif text == "buffer":
            name = src.next("a name").text.upper()
            size_token = src.next("a size")
            size = parse_number(size_token.text)
            if size is None:
                raise src.error(line, "buffer %s: not a number" % name)
            image.align(line)
            image.define(name, "var", line, address=image.here)
            for _ in range(size):
                image.byte(0, line)
            image.align(line)
        elif text in ("immediate", "compile-only"):
            if image.last_header is None:
                raise src.error(line, "%s: no word before it" % text)
            flag = FLAG_IMMEDIATE if text == "immediate" else FLAG_COMPILE_ONLY
            image.ram[image.last_header + 6] |= flag
        elif text == "set":
            name = src.next("a name").text.upper()
            value = src.next("a value").text
            image.sets.append((name, value, line))
        else:
            raise src.error(line, "unexpected %s" % text)

    if help_intro is None:
        raise Error("forth.fs: no help-text")

    image.align(0)

    # Forward references.
    for address, name, kind, line in image.fixups:
        target = image.words.get(name)
        if target is None:
            raise Error("forth.fs:%d: unknown word %s" % (line, name))
        if kind in ("call", "jump") and target["kind"] != "colon":
            raise Error("forth.fs:%d: %s is used before it's defined"
                        % (line, name))
        if "xt" not in target:
            raise Error("forth.fs:%d: %s has no code" % (line, name))
        xt = target["xt"]
        if kind == "lit":
            image.put(address, LIT | xt)
        else:
            image.put(address, image.get(address) | (xt >> 1))

    # A named word whose code is one instruction that changes the return
    # stack, then EXIT, would be copied into the words that use it, where it
    # would change their return stack: refuse it.
    for word in image.words.values():
        if word["kind"] == "colon" and word["visible"]:
            first = image.get(word["xt"])
            if ((first & 0xE000) == ALU and (first & RETURN) == 0
                    and (first & 0x000C) != 0
                    and image.get(word["xt"] + 2) == EXIT):
                raise Error("forth.fs:%d: %s is one return stack change and "
                            "EXIT: make it internal" % (word["line"],
                                                        word["name"]))

    # The sets, kernel-id last.
    kernel_id_var = None
    for name, value, line in image.sets:
        target = image.words.get(name)
        if target is None or target["kind"] != "var":
            raise Error("forth.fs:%d: set %s: not a var" % (line, name))
        if value == "kernel-id":
            kernel_id_var = target["address"]
            continue
        if value == "here":
            number = image.here
        elif value == "latest":
            number = image.latest
        else:
            number = parse_number(value)
            if number is None:
                raise Error("forth.fs:%d: set %s: bad value %s"
                            % (line, name, value))
        image.put(target["address"], number)
    if kernel_id_var is not None:
        image.put(kernel_id_var, 0)
        h = 0
        for address in range(0, image.here, 2):
            h = (h * 31 + image.get(address)) & 0xFFFF
        image.put(kernel_id_var, h)

    if len(image.help) > HELP_BYTES:
        raise Error("forth.fs: the help text is %d bytes, more than %d"
                    % (len(image.help), HELP_BYTES))
    return image


def write_hex(path, data, cells):
    with open(path, "w", encoding="ascii", newline="\n") as f:
        for i in range(cells):
            low = data[2 * i] if 2 * i < len(data) else 0
            high = data[2 * i + 1] if 2 * i + 1 < len(data) else 0
            f.write("%04x\n" % (low | (high << 8)))


def main():
    try:
        image = build(Source(SOURCE))
    except Error as error:
        print(error, file=sys.stderr)
        return 1
    write_hex(RAM_HEX, image.ram, RAM_BYTES // 2)
    write_hex(HELP_HEX, image.help, HELP_BYTES // 2)
    print("forth.hex: the system uses %d of %d bytes (%d free for your words)"
          % (image.here, IMAGE_LIMIT, IMAGE_LIMIT - image.here))
    print("help.hex: the help text uses %d of %d bytes"
          % (len(image.help), HELP_BYTES))
    return 0


if __name__ == "__main__":
    sys.exit(main())
