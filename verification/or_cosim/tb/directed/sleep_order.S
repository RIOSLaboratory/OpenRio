/* Wrong-path store and AMO must not reach memory. A pending, locally
 * enabled MSIP wakes WFI while global interrupts are disabled. */
.option norvc
.section .text.init,"ax"
.global _start
_start:
    la s0, guard
    li t0, 7
    sd t0, 0(s0)
    ld t1, 0(s0)
    beq t0, t1, taken
    sd zero, 0(s0)
    amoadd.d t1, t0, (s0)
taken:
    ld t1, 0(s0)
    bne t1, t0, fail
    li t2, 0x118000000         /* CLINT msip[0] */
    li t1, 1
    sw t1, 0(t2)
    li t1, 8
    csrw mie, t1
    wfi
    ld t1, 0(s0)
    bne t1, t0, fail
    li gp, 1
    j done
fail:
    li gp, 3
done:
    la t0, tohost
    sd gp, 0(t0)
1:  j 1b
.section .tohost,"aw"
.balign 64
.global tohost,fromhost
tohost: .dword 0
fromhost: .dword 0
.section .data,"aw"
.balign 8
guard: .dword 0
