# Forth engine

A small computer, made in the FPGA of the pico2-ice, that runs a Forth system
you talk to over the USB serial port. `main.v` says what's inside.

## Try it

1. Upload it.
2. Open Tools > Serial Monitor at 115200 baud, and press Enter.
   The board shows two serial ports: `main.v` says which one to use.
3. Type `2 3 + .` and press Enter: it prints 5. `HELP` lists what you can
   type, and `HELP <word>` explains one.

## Benchmark

A benchmark tells how fast the CPU runs a program. This one is a sieve of
Eratosthenes: it finds the prime numbers below 501, 10000 times over, and
times the whole run with the board's millisecond counter.

1. Copy the program below and paste it into the Serial Monitor.
2. Type `TIMED` and press Enter.

```forth
501 CONSTANT SIZE        \ Looks for primes below 501.
10000 CONSTANT TIMES     \ How many times the sieve runs.
VARIABLE FLAGS 500 ALLOT \ One byte per number: 1 while it may be prime.

: CLEAR-SIEVE
  SIZE 0 DO 1 FLAGS I + C! LOOP ;

: SIEVE
  CLEAR-SIEVE
  2 BEGIN
    DUP FLAGS + C@ IF
      DUP DUP + BEGIN
        0 OVER FLAGS + C!
        OVER +
      DUP SIZE < 0= UNTIL
      DROP
    THEN
    1+
  DUP DUP * SIZE < 0= UNTIL
  DROP ;

: COUNT-PRIMES
  0 SIZE 2 DO FLAGS I + C@ IF 1+ THEN LOOP ;

: BENCH
  TIMES 0 DO SIEVE LOOP COUNT-PRIMES . ;

: TIMED
  MS-COUNT @ BENCH MS-COUNT @ SWAP - U. ." ms" ;
```

It prints 95, the number of primes below 501, then how long the run took,
in milliseconds. A faster CPU, or a faster clock, takes less time.

- The millisecond counter counts to 65535 and then starts over at 0, so a
  run longer than about 65 seconds gives a wrong time. If yours does, type
  `FORGET SIZE` to remove the program, and paste it again with a smaller
  `TIMES`.
- The sieve is the one BYTE magazine made popular, written for this Forth,
  so its times compare with this example's on other boards, not with other
  computers' published results.
- This Forth has no `CREATE`, `WHILE` or `REPEAT`: the program uses
  `VARIABLE` with `ALLOT`, and `BEGIN ... UNTIL` loops, instead.
