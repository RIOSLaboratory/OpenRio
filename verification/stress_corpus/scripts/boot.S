# snippy bare-metal runtime for v5 cosim (rtl_core)
# entry 0x8000_0000, tohost 0x8000_1000, fromhost 0x8000_1040
# only hart 0 runs; GPRs pre-poisoned with a legal data-section address so that
# stray address arithmetic lands in RAM instead of faulting.

.section .text.init
.globl _start
_start:
    csrr t0, mhartid
    bnez t0, park

    .option push
    .option norelax
    la gp, __global_pointer$
    .option pop

    li t0, 0x7800            # mstatus.FS = Dirty (safe even with no F regs)
    csrs mstatus, t0

    la t0, trap_handler
    csrw mtvec, t0

    la sp, stack_top
    csrw mscratch, x0

    li t0, 0x80040000        # data section base: legal address
    mv ra, t0
    mv tp, t0
    mv t1, t0
    mv t2, t0
    mv s0, t0
    mv s1, t0
    mv a0, t0
    mv a1, t0
    mv a2, t0
    mv a3, t0
    mv a4, t0
    mv a5, t0
    mv a6, t0
    mv a7, t0
    mv s2, t0
    mv s3, t0
    mv s4, t0
    mv s5, t0
    mv s6, t0
    mv s7, t0
    mv s8, t0
    mv s9, t0
    mv s10, t0
    mv s11, t0
    mv t3, t0
    mv t4, t0
    mv t5, t0
    mv t6, t0
    mv t0, s0
    li s0, 0

    # ---- (a) 初始化浮点寄存器 f0..f31 = 0.0 --------------------------------
    # 规范里复位后 FPR 内容 unconstrained。snippy 生成的指令可能读一个从未
    # 写过的 FPR（branch_s100111_n1000 的第一条浮点指令 feq.d s3,ft9,ft5
    # 就是），DUT/ISA 模型是 0、spike 是别的值 ⇒ 假分歧（UB）。
    # 上面第 17 行已把 mstatus.FS 置 Dirty，这里 FP load 合法。
    # 顺带把 fcsr（fflags 5 bit = 0，frm = RNE）也清掉，舍入方式也确定下来。
    sd   x0, -8(sp)
    fld  f0,  -8(sp)
    fld  f1,  -8(sp)
    fld  f2,  -8(sp)
    fld  f3,  -8(sp)
    fld  f4,  -8(sp)
    fld  f5,  -8(sp)
    fld  f6,  -8(sp)
    fld  f7,  -8(sp)
    fld  f8,  -8(sp)
    fld  f9,  -8(sp)
    fld  f10, -8(sp)
    fld  f11, -8(sp)
    fld  f12, -8(sp)
    fld  f13, -8(sp)
    fld  f14, -8(sp)
    fld  f15, -8(sp)
    fld  f16, -8(sp)
    fld  f17, -8(sp)
    fld  f18, -8(sp)
    fld  f19, -8(sp)
    fld  f20, -8(sp)
    fld  f21, -8(sp)
    fld  f22, -8(sp)
    fld  f23, -8(sp)
    fld  f24, -8(sp)
    fld  f25, -8(sp)
    fld  f26, -8(sp)
    fld  f27, -8(sp)
    fld  f28, -8(sp)
    fld  f29, -8(sp)
    fld  f30, -8(sp)
    fld  f31, -8(sp)
    csrw fcsr, x0

    call SnippyFunction

exit_program:
    li t0, 1
    la t1, tohost
    sd t0, 0(t1)
park:
    j park

exit_error:
    li t0, 3
    la t1, tohost
    sd t0, 0(t1)
    j park

    .align 4
    .option push
    .option norvc
trap_handler:
    csrrw t6, mscratch, t6
    csrr t6, mcause
    li t5, 3
    beq t6, t5, handle_normal_exit
    li t5, 1
    beq t6, t5, handle_error_exit
skip_instruction:
    csrr t6, mepc
    lhu t5, 0(t6)
    li t4, 3
    and t5, t5, t4
    beq t5, t4, add_4
add_2:
    addi t6, t6, 2
    j update_mepc
add_4:
    addi t6, t6, 4
update_mepc:
    csrw mepc, t6
    csrrw t6, mscratch, t6
    mret

handle_normal_exit:
    csrrw t6, mscratch, t6
    j exit_program
handle_error_exit:
    csrrw t6, mscratch, t6
    j exit_error
    .option pop

# HTIF mailboxes: fixed by the cosim convention
.section .tohost,"aw",@progbits
.align 6
.globl tohost
tohost:
    .dword 0

.section .fromhost,"aw",@progbits
.align 6
.globl fromhost
fromhost:
    .dword 0

.section .bss
.align 4
stack_bottom:
    .skip 16384
stack_top:
