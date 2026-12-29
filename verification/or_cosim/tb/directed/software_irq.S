/* A locally pending supervisor software interrupt reaches the M-mode handler.
 * MRET must resume at the first instruction that did not retire. */
.option norvc
.section .text.init,"ax"
.global _start
_start:
    li s1, 0
    la t0, handler
    csrw mtvec, t0
    li t1,2
    csrs mie,t1
    csrs mip,t1
    csrsi mstatus,8
    beqz s1,fail
    li gp,1
    j done
.balign 4
handler:
    csrr t2,mcause
    li t3,0x8000000000000001
    bne t2,t3,fail
    csrc mip,t1
    li s1,1
    mret
fail:
    li gp,3
done:
    la t0,tohost
    sd gp,0(t0)
1:  j 1b
.section .tohost,"aw"
.balign 64
.global tohost,fromhost
tohost: .dword 0
fromhost: .dword 0
