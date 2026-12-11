// Save and restore the callee-saved kernel context.

    .text
    .globl switch_to
    .align 2
    # 【答辩重点】a0=&旧context，a1=&新context，每项8字节。
    # C调用约定负责调用者保存寄存器，这里保存ra、sp及被调用者保存寄存器s0～s11。
    # 以下sd保存旧线程的返回位置、栈和寄存器。
switch_to:
    sd ra, 0(a0)
    sd sp, 8(a0)
    sd s0, 16(a0)
    sd s1, 24(a0)
    sd s2, 32(a0)
    sd s3, 40(a0)
    sd s4, 48(a0)
    sd s5, 56(a0)
    sd s6, 64(a0)
    sd s7, 72(a0)
    sd s8, 80(a0)
    sd s9, 88(a0)
    sd s10, 96(a0)
    sd s11, 104(a0)

    # 以下ld恢复目标线程。首次ra=forkret，再次运行时ra是先前的切换返回点。
    ld ra, 0(a1)
    ld sp, 8(a1)
    ld s0, 16(a1)
    ld s1, 24(a1)
    ld s2, 32(a1)
    ld s3, 40(a1)
    ld s4, 48(a1)
    ld s5, 56(a1)
    ld s6, 64(a1)
    ld s7, 72(a1)
    ld s8, 80(a1)
    ld s9, 88(a1)
    ld s10, 96(a1)
    ld s11, 104(a1)
    # ret跳到加载后的ra，CPU由此开始执行目标线程。
    ret
