# Lab 5 实验报告

## 实验基本信息

| 项目 | 内容 |
|---|---|
| 实验名称 | Lab 5 · 用户进程管理 |
| 小组成员 | 2513333-张翌辰、2514195-郝春捷、2513191-陈大伟 |
| 完成日期 | 2026-12-04 |

### 小组分工

| 成员 | 负责内容 |
|---|---|
| 2513333-张翌辰 | 功能模块一、二 |
| 2514195-郝春捷 | 功能模块三、四 |
| 2513191-陈大伟 | 扩展练习一、二 |

## 一、实验目的

1. 理解 uCore 如何从内核线程启动首个用户进程，包括 ELF 装载、用户地址空间建立和首次进入 U 态。
2. 跟踪 RISC-V 系统调用从 `ecall` 进入内核、经 `trapframe` 分发、再经 `sret` 返回用户态的过程。
3. 理解 `fork`、`exec`、`exit`、`wait`、`yield` 和 `kill` 对进程状态、地址空间、调度和资源回收的影响。
4. 用模块级 spec 和 prompt 约束 AI 辅助实现，再用测试和寄存器观测核验代码行为。

## 二、实验环境

目标架构为 RISC-V RV64，uCore 内核运行于 QEMU `virt` 虚拟机的 S 态，用户程序运行于 U 态。基础运行和自动评分在 WSL 2 的 Ubuntu 24.04.4 LTS 中复核，使用 `riscv64-unknown-elf-gcc` 13.2.0、QEMU 4.1.1 和 `gdb-multiarch` 15.1。归档的双 GDB 原始日志使用带调试符号的 QEMU 8.2.2，本报告中的双 GDB 截图来自 QEMU 4.1.1 复测。两次调试都分别观察宿主模拟器和客户机。

| 成员 | AI 编程工具 | 底层模型 | 备注 |
|---|---|---|---|
| 2513333-张翌辰 | Claude Code | DeepSeek-V4.1-Flash | Effort (High) |
| 2514195-郝春捷 | Claude Code | chatgpt6.2-sol | |
| 2513191-陈大伟 | Deepseek-harness | DeepSeek-V4.1-Flash | Effort (High) |

## 三、实验整体逻辑分析

Lab 2–4 已经建立物理页分配、虚拟地址管理、内核线程和调度机制。本实验把这些机制接到用户态。用户程序拥有自己的用户虚拟地址空间和用户栈，进入内核时在内核栈上保存异常现场。内核通过系统调用提供进程管理和输出服务，并在调度或处理完成后恢复用户现场。

按实现依赖，可以先打通异常入口、系统调用分发和返回路径，明确 `trapframe` 与寄存器约定。然后用同一条返回路径启动首个用户程序，验证 ELF 映射、入口地址和用户栈。具备可运行的用户进程后，再复用内核线程的创建框架实现 `fork`，补上用户地址空间和陷入现场的复制。最后接通 `yield`、`kill`、`exit` 与 `wait`，验证父子进程可以运行、阻塞、唤醒并彻底回收。`wait` 同时服务于 `init_main` 的启动收尾，因此从首次启动开始就需要考虑退出路径。

## 四、实验内容与实现

完整的可复现提示词收录在 [prompt.md](prompts/prompt.md)，按指导书的 `[PROMPT]`、`[RELY]`、`[GUARANTEE]` 和 `[SPECIFICATION]` 四段式整理。各模块在本节保留实现说明与提示词要点，排查记录以代码差异、源码注释与实测输出为依据。

### 功能模块一 · 用户态系统调用

**负责人**　2513333-张翌辰

**涉及代码**　`exception_handler` 和 `trap`（[trap.c](kern/trap/trap.c)），`syscall` 与各 `sys_*`（[内核 syscall.c](kern/syscall/syscall.c)），用户态 `syscall`（[用户库 syscall.c](user/libs/syscall.c)），`SAVE_ALL` 和 `RESTORE_ALL`（[trapentry.S](kern/trap/trapentry.S)）。

**实现与 spec**

- `a0` 在进入内核时存系统调用号，`a1–a5` 存参数，`a0` 在返回时存结果。用户封装以显式寄存器约束执行 `ecall`，未使用的参数在封装处补零。`trap` 暂存 `current->tf`，并令它指向本次陷入现场。
- `exception_handler` 识别 `CAUSE_USER_ECALL` 后将 `tf->epc` 加 4。`syscall` 检查调用号范围和对应表项，对越界号或空槽返回 `-E_INVAL`，并通过 `sys_*` 将有效请求转给 `do_*` 或控制台、页表接口。`do_wait` 和 `do_execve` 按各自的读写要求检查用户地址。
- 来自 U 态的 trap 用 `sscratch` 取出内核栈顶，保存用户 `sp` 后在内核栈上建立 36 个寄存器宽度的陷入帧。S 态 trap 沿用当前内核栈。返回时按 `SPP` 恢复 `sscratch` 约定，回 U 态时写内核栈顶，回 S 态时清零。先恢复 `sstatus`、`sepc` 和通用寄存器，最后恢复 `sp`，再执行 `sret`。
- 验收关注 `hello` 的 PID 与控制台输出、评分脚本注入的非法系统调用号，以及 `badarg` 对错误用户指针的检查。

**提示词（复现版）**

```text
阅读 libs/unistd.h、user/libs/syscall.c、kern/trap/trapentry.S 和
kern/syscall/syscall.c。补全用户 ecall 的异常入口与系统调用分发，按
a0=调用号/返回值、a1–a5=参数实现。只对 CAUSE_USER_ECALL 推进 epc 4 字节。
检查分发表边界与空槽，沿用 do_* 的用户地址校验。说明从 U 态与 S 态进入
trap 时的栈区别，核对 RESTORE_ALL 恢复 sscratch 与 sp 的顺序。
用 hello、badarg 及内核注入的系统调用测试验证。
```

### 功能模块二 · 创建并加载首个用户进程

**负责人**　2513333-张翌辰

**涉及代码**　`proc_init`、`alloc_proc`、`kernel_thread`、`init_main`、`user_main`、`kernel_execve`、`do_execve`、`load_icode` 和 `do_wait`。见 [proc.c](kern/process/proc.c)。

**实现与 spec**

1. `proc_init` 先建立 PID 0 的 `idleproc`，再创建 PID 1 的 `initproc`。`init_main` 创建运行 `user_main` 的内核线程并等待其后代退出。默认程序是 `hello`，评分时由 `TEST` 指定镜像中的用户程序。
2. `kernel_execve` 在当前进程的内核栈顶安排 `trapframe`，调用 `do_execve` 后通过 `forkrets → __trapret → sret` 启动用户程序。该路径复用同一个进程控制块与 PID。`do_execve` 对已有用户地址空间的进程先暂存程序名和 ELF 数据，再切回启动页表并按引用计数回收旧地址空间。已通过参数校验但装载失败时，当前实现通过 `do_exit` 收尾。
3. `load_icode` 校验 ELF 头、程序头表和可装载段边界，建立对应 VMA 和 Sv39 映射。每页先清零，再复制 ELF 段的文件内容，因此 BSS 保持为零。用户栈保留底部未映射保护页。页表切换后刷新 TLB，并用 `fence.i` 同步指令取用。
4. 启动现场应使 `sp = USTACKTOP`、`epc = e_entry`，清 `SPP` 和 `SIE`、置 `SPIE`。`sret` 由 `SPP` 决定目标特权级，并从 `sepc` 取下一条指令地址。`hello` 验证首个用户进程能执行并返回，`testbss` 验证 BSS 初始值。

**提示词（复现版）**

```text
沿 proc_init → init_main → user_main → kernel_execve 追踪镜像符号，
补齐 do_execve 和 load_icode。校验 ELF 头及可装载段范围，按段权限
映射用户页，复制文件数据并将 BSS 清零，使用户栈底保留保护页。
切换 satp 后刷新 TLB，设置 trapframe 的 epc、sp、SPP 和 SPIE，
通过 forkrets 和 __trapret 执行 sret。说明装载失败的清理顺序，
以及 init_main 如何等待回收子进程。用 hello 与 testbss 验证。
```

### 功能模块三 · 复制用户进程

**负责人**　2514195-郝春捷

**涉及代码**　`do_fork`、`copy_thread`、`copy_mm`（[proc.c](kern/process/proc.c)），`dup_mmap`（[vmm.c](kern/mm/vmm.c)），`copy_range`（[pmm.c](kern/mm/pmm.c)）。

**实现与 spec**

- `do_fork` 检查进程数上限，分配 PCB 和内核栈，准备地址空间与首次调度上下文，再分配 PID、接入父子的关系链与 PID 哈希表，最后把子进程置为可运行。错误路径释放已分配的资源。
- 普通 `fork` 通过 `dup_mmap` 逐个复制 VMA，再由 `copy_range` 为已映射的用户页分配新页、复制完整页内容并保留用户权限。未映射页仍保持空缺，包含用户栈保护页。`CLONE_VM` 走共享 `mm` 并增加引用的路径，无用户 `mm` 的内核线程继续使用启动页表。
- `copy_thread` 基于父进程的 `trapframe` 构造子进程现场，把子进程 `a0` 设为 0。父进程通过系统调用返回得到子 PID。两边从已推进的 `epc` 继续执行。`forktest` 验证批量创建与回收，`exit` 同时检查父子分支和退出码。

**提示词（复现版）**

```text
复用 do_fork 的 PCB、内核栈和调度上下文，完成 copy_mm、dup_mmap
和 copy_range。区分内核线程、CLONE_VM 和普通 fork。普通 fork
只复制有效用户页，保持 VMA 与叶子 PTE 权限，跳过空洞，检查页分配
和映射失败的回滚。要求父进程返回子 PID、子进程返回 0，所有资源就绪后
才登记并唤醒子进程。用 exit、forktest 和 init 的内存检查验证。
```

### 功能模块四 · 退出、让出 CPU 与终止进程

**负责人**　2514195-郝春捷

**涉及代码**　`do_exit`、`do_wait`、`do_yield`、`do_kill`（[proc.c](kern/process/proc.c)），`wakeup_proc` 与 `schedule`（[sched.c](kern/schedule/sched.c)），返回用户态前的退出和调度检查（[trap.c](kern/trap/trap.c)）。

**实现与 spec**

- `do_exit` 切回启动页表并减少旧 `mm` 的引用，最后一个引用释放用户页和页表。随后写入退出码，将当前进程置为 `PROC_ZOMBIE`，唤醒等待它的父进程，并把自己的子进程移交给 `initproc`，最后交给调度器。
- `do_wait` 支持等待指定子进程或任意子进程。存在目标但尚未退出时，父进程进入 `PROC_SLEEPING`，设置 `WT_CHILD`，被唤醒后重新扫描。找到僵尸后将退出码写入已检验的目的地址，移除进程关系和索引，释放内核栈和 PCB。没有匹配子进程时返回 `-E_BAD_PROC`。
- `do_yield` 设置 `need_resched`，返回用户态前的 `trap` 检查该标志并调用调度器。`do_kill` 为合法目标设置 `PF_EXITING`，必要时唤醒处于可中断等待的目标，目标随后在 `trap` 返回路径或 `do_wait` 的唤醒检查中进入退出流程。
- `yield` 验证主动让出后能继续执行，`spin` 验证终止与等待，`exit` 验证退出码和重复等待的结果。最后由 `init_main` 检查进程列表、空闲页数和内核分配量是否回到运行前状态。

**提示词（复现版）**

```text
根据 proc_struct 的 state、wait_state 和 flags 实现 exit、wait、yield
与 kill。要求 exit 先释放用户地址空间，再在临界区发布退出码和僵尸状态，
唤醒父进程并把孤儿交给 initproc。wait 要校验退出码指针，睡眠后重查状态，
由父进程释放僵尸的内核栈与 PCB。说明 need_resched 和 PF_EXITING 的消费位置，
检查空 PID、重复 kill 及无匹配子进程的返回值。用 yield、spin、exit 和 badarg 验证。
```

### 实现排查记录

以下问题及修正可由源码、初始压缩包和调试手册核对。

| 问题 | 原因与修正 | 验证依据 |
|---|---|---|
| 用户系统调用的寄存器值可能受编译结果影响 | 初始封装固定读取 5 个可变参数，部分调用实参不足，还把 RV64 的 8 字节寄存器写入 `int` 输出槽。现使用定长参数、显式寄存器约束和 `a0` 读写操作数。 | `hello` 输出 PID，`badarg` 与注入检查覆盖错误参数和非法调用号 |
| 除零用例受 C 优化影响 | C 的整数除零属于未定义行为。`divzero.c` 改用 `divw` 观测 RISC-V 定义的除零商 `-1`。 | `divzero` 评分检查 `value is -1.` |
| 批量 `fork` 后空闲页数断言可能失败 | `kfree` 归还的块可能仍留在 SLOB 空闲链表，造成整页已空闲但物理页统计尚未恢复。`slob_trim` 在保护空闲链表的情况下将完整空闲页归还物理页分配器。 | `forktest` 结束后检查 `init check memory pass.` |

### 分支任务 · 双 GDB 观察系统调用与返回

三终端各司其职。终端 1 运行带符号的 QEMU，终端 2 用宿主 GDB 调试 QEMU 的 vCPU 实现，终端 3 用 `make gdb` 远程调试客户机。终端 3 通过 `add-symbol-file obj/__user_hello.out` 加载 `hello` 的符号，在 `user/libs/syscall.c:sys_getpid` 和实际的 `ecall` 指令地址停住。`sret` 的地址来自 `bin/kernel` 的 `__trapret` 反汇编。完整指令和断点顺序见 [三终端 GDB 演示操作手册](Lab5三终端GDB演示操作手册.md)。

#### 客户机执行路径

```text
hello main → getpid → 用户 sys_getpid → ecall
  → __alltraps → trap → trap_dispatch → exception_handler
  → syscall → 内核 sys_getpid → trapframe.a0
  → __trapret → sret → 用户 ecall 的下一条指令
```

这是按源码展开的路径。内联函数与汇编入口在 `bt` 中显示的帧数会随编译优化变化。GDB 记录中，调用前 `a0=18`，处理后 `a0=2`，含义由 `SYS_getpid` 变成当前进程 PID。陷入时 `sepc` 指向 `ecall`，内核将该地址推进 4 字节，返回后用户 PC 应为 `ecall_pc+4`。`sret` 执行之前，`__trapret` 已恢复用户 `sp` 和 `a0`。

#### QEMU 源码与 TCG

以下源码链接用于对照 QEMU 8.2.2 的实现。两次实验的断点位置、调用栈和寄存器值见下文的日志摘录与复测截图。

- **进入 S 态。** RISC-V 解码器识别 `ecall` 后进入 `trans_ecall`，生成更新客户机 PC 和调用异常 helper 的 TCG 操作。生成代码运行时，异常退出当前 TB，CPU 执行循环再进入 `riscv_cpu_do_interrupt`。对于委托给 S 态的 U 态环境调用，QEMU 保存 `sepc`，写 `scause=8`，保存原特权级和中断使能状态，再从 `stvec` 确定异常入口并切到 S 态。宿主断点可按 `cs->exception_index == 8` 过滤目标异常。 [指令翻译](https://github.com/qemu/qemu/blob/v8.2.2/target/riscv/insn_trans/trans_privileged.c.inc) · [异常生成](https://github.com/qemu/qemu/blob/v8.2.2/target/riscv/translate.c) · [异常处理](https://raw.githubusercontent.com/qemu/qemu/v8.2.2/target/riscv/cpu_helper.c)
- **返回 U 态。** `trans_sret` 生成对 `helper_sret` 的调用并结束当前 TB。helper 读取 `sepc` 与 `SPP`，按 `SPIE` 恢复 `SIE`，更新相关状态位，并调用 `riscv_cpu_set_mode`。返回的目标地址写入客户机 PC，QEMU 据新的 PC 和特权状态选择后续 TB。`helper_sret` 入口可按 `SPP=0` 过滤，观察 `priv` 从 1 恢复为 0。 [返回指令翻译](https://github.com/qemu/qemu/blob/v8.2.2/target/riscv/insn_trans/trans_privileged.c.inc) · [helper_sret](https://github.com/qemu/qemu/blob/v8.2.2/target/riscv/op_helper.c)
- **与 Lab 2 的关系。** 两次实验都借助 QEMU 的 TCG 执行客户机指令。Lab 2 的观测点是访存遇到 TLB 未命中后进行的地址翻译，Lab 5 的观测点是解码和执行特权控制流指令后发生的状态变化。TB 保存翻译时依赖的 CPU 状态，特权级改变后需要按新状态查找或生成 TB。 [QEMU TCG 文档](https://www.qemu.org/docs/master/devel/tcg.html)

#### QEMU 8.2.2 原始调试记录

小组归档 `Lab5实验日志` 保存了完整单步和简短演示两次记录。完整记录由 `double-gdb-host.log`、`double-gdb-guest.log` 和 `double-gdb-qemu.log` 组成。

| 步骤 | 日志中的操作与观察 |
|---|---|
| 定位客户机系统调用 | 加载 `obj/__user_hello.out` 后反汇编 `sys_getpid`，在 `0x800094` 的 `ecall` 处读到 `a0=0x12`。 |
| 跟踪宿主异常入口 | 在 `riscv_cpu_do_interrupt` 设置 `cs->exception_index == 8` 的条件断点。入口处 `priv=0`，执行 `finish` 后 `priv=1`、`scause=0x8`、`sepc=0x800094`，客户机 PC 进入 `__alltraps`。 |
| 核查客户机分发和现场恢复 | 在内核 `syscall` 处读到 `current->pid=2` 与 `current->tf->gpr.a0=0x12`。逐条单步经过 `RESTORE_ALL`，观察 `sstatus`、`sepc`、`sscratch`、`a0` 和最后的 `sp` 恢复。 |
| 跟踪宿主返回及客户机返回点 | 在 `helper_sret` 入口读到 `priv=1`、`sepc=0x800098`，运行到该构建中 `op_helper.c:316` 的 `return retpc` 时 `priv=0`。客户机回到 `0x800098`，`a0=2`。 |

宿主侧 `bt 4` 记录了两条调用栈。以下按执行方向排列，省略地址和参数。

```text
ecall: cpu_exec_setjmp → cpu_exec_loop → cpu_handle_exception → riscv_cpu_do_interrupt
sret:  cpu_loop_exec_tb → cpu_tb_exec → code_gen_buffer → helper_sret
```

简短演示的 `short-demo-host.log`、`short-demo-guest.log` 和 `short-demo-qemu.log` 复核了同样的寄存器变化。演示版使用一次性断点 `tbreak`、`thbreak`，客户机用本地 `objdump` 定位 `sret`，直接运行到返回指令。宿主仍在 `helper_sret` 的返回语句处读取特权级，避免在演示时单步进入动态生成的代码。这些日志可核对实际命令、输出和调整后的调试流程，原始 AI 对话未随日志归档。

#### QEMU 4.1.1 双 GDB 复测

| 观察点 | 本次双 GDB 实测 |
|---|---|
| 用户 `ecall` 前 | `a0=18`（`SYS_getpid`） |
| QEMU 进入异常 | `priv` 由 0 变 1，`scause=8` |
| 内核 `sret` 前 | `a0=2`，`sepc` 指向用户 `ecall` 的下一条指令 |
| QEMU 执行 `helper_sret` 后 | `priv` 由 1 变 0 |
| 回到用户态 | `pc=ecall_pc+4`，`a0=2` |

宿主 GDB 在 `riscv_cpu_do_interrupt` 入口及返回后读取 `priv` 和 `scause`，在 `helper_sret` 入口及其第 101 行读取 `priv` 和 `sepc`。`sret` 的宿主调用栈中，`helper_sret` 的上一帧为 `code_gen_buffer`，对应 TCG 生成的宿主机代码。

![宿主 GDB 实测 ecall 和 sret 的特权级变化及调用栈](images/lab5-gdb-host.jpg)

客户机 GDB 对同一次调用设置断点并读取以下寄存器。地址随构建变化。

| 客户机断点 | 本次复测 |
|---|---|
| 用户 `ecall` | `pc=0x800094`，`a0=0x12` |
| `__alltraps` 入口 | `scause=0x8`，`sepc=0x800094` |
| `__trapret` 中的 `sret` | `pc=0xffffffffc0200d90`，`sepc=0x800098`，`a0=0x2` |
| 返回用户态 | `pc=0x800098`（`ecall_pc+4`），`a0=0x2` |

本次在内核 `syscall` 处执行 `bt`，GDB 展开了 `syscall → trap_dispatch → trap → __alltraps`，到汇编入口时停止回溯。返回用户态时，`pc` 比调用地址大 4，`a0` 等于 2。

![客户机 GDB 实测系统调用入口、sret 和用户态返回寄存器](images/lab5-gdb-guest.jpg)

手册记录了几个调试排查方法。`make gdb` 初始只加载内核符号，用户断点找不到源文件时须补载用户 ELF 符号。宿主 GDB 暂停 QEMU 后，客户机 GDB 等待响应属于正常现象，宿主继续运行后再操作客户机。若出现 `No registers`，先用 `info inferiors` 检查远程目标，再核对 QEMU 进程是否仍在。调试时用本地 `objdump` 定位 `sret`，可以在客户机仍停于用户态时取得内核指令地址。宿主在 `helper_sret` 内运行到返回语句，便可在尚未回到 TCG 动态代码时查看特权级变化。

### 扩展练习一 · 写时复制（COW）设计

**负责人**　2513191-陈大伟

当前代码的普通 `fork` 在 `copy_range` 中逐页分配和复制。COW 扩展目前完成设计分析，尚无实现与实测结果。

| 页面状态 | 触发事件 | 所需转换 |
|---|---|---|
| 私有、可写 | `fork` | 父子指向同一物理页，清叶子 PTE 的写权限并设软件 COW 标记，增加引用并刷新父进程相关 TLB |
| 共享、COW 只读 | 合法写缺页且引用数大于 1 | 分配新页并复制，写入方改映射到新页并恢复写权限，减少旧页引用，重试原写指令 |
| 单引用、仍有 COW 标记 | 合法写缺页 | 就地恢复写权限并清除 COW 标记，刷新 TLB 后重试 |
| 原始只读页 | 写入 | 保持只读，按访问异常处理 |
| 共享或私有 | `exit`、`exec`、取消映射 | 释放对应映射引用，引用归零时释放物理页 |

设计中可用 RISC-V PTE 的 RSW 位区分 COW 共享页和本来只读的页，VMA 仍记录原有写权限。需同时验证 `copy_range` 的权限掩码、内核向用户缓冲区写入的路径、失败回滚以及引用计数和 TLB 的一致性。验收用例应覆盖父子分别写同一虚拟地址、父子以不同顺序退出、多次 `fork`、只读页保护和内存不足后的资源回收。

### 扩展练习二 · 用户程序何时进入内存

**负责人**　2513191-陈大伟

[Makefile](Makefile) 先把用户程序链接成独立 ELF（如 `obj/__user_hello.out`），再用 `--format=binary` 把 ELF 的原始字节链接进内核。QEMU 启动时装入 `bin/ucore.img`，这些 ELF 字节已经随着内核镜像进入物理内存。后来 `user_main` 通过链接器生成的 `_start`、`_size` 符号取得 ELF 数据，由 `load_icode` 把可装载段映射到该进程的用户地址空间并建立用户栈。

通用操作系统通常由 `exec` 从文件系统取得可执行文件，按段建立映射，部分页面可按缺页需求从文件或页缓存调入。本实验采用镜像内嵌和提前分配用户页的方案，便于在实验尚未引入完整文件系统时观察用户态启动和系统调用。

## 五、测试与验证

2026-12-11 在 WSL 中复跑以下命令。截图展示实际运行日志的关键输出。

### 基础运行 · `make qemu`

在独立副本中从源码构建并运行。默认用户程序输出 PID 2，随后 `init_main` 确认全部用户进程退出且内存统计恢复。最后的 `all processes finished` 来自代码中的收尾 `panic`，其路径执行 SBI 关机。

```text
kernel_execve: pid = 2, name = "hello".
Hello world!!.
I am process 2.
hello pass.
all user-mode processes have quit.
init check memory pass.
kernel panic at kern/process/proc.c:604:
    all processes finished
```

![make qemu 实测启动、hello 执行和内存回收检查](images/lab5-qemu.jpg)

### 自动评分 · `make grade`

对当前代码复跑 `make grade`，13 个用户程序及各项内核自检通过，最终为 `Total Score: 130/130`。其中包括注入的 `Process Create`、`Syscall`、`Process Control` 自检，以及页分配、页表和 VMA 自检。

本次用 `make grade GDB='gdb-multiarch bin/kernel'` 消除旧版 QEMU 远程调试接口的架构识别问题。首次连接报 `Truncated register 37 in remote 'g' packet`，给 GDB 加载内核 ELF 后可正确识别 RV64 并继续启动测试。评分脚本和内核代码均使用工作区原版。

| 用例 | 验证内容 |
|---|---|
| `hello`、`testbss`、`pgdir` | 用户 ELF 启动、PID 与输出、BSS 清零、页表遍历 |
| `softint`、`faultread`、`faultreadkernel` | 用户异常终止，以及对非法地址或跨权限读取的处理 |
| `badsegment` | 用户程序调用 `panic` 后退出，内核回收进程 |
| `divzero`、`badarg` | 指令级整数除零结果和非法用户参数的处理 |
| `yield`、`exit`、`spin`、`forktest` | 让出 CPU、父子返回值与退出码、终止、批量回收 |

![make grade 的 13 项用例及总分 130 比 130](images/lab5-grade.jpg)

### 原始评分与补充用例

小组归档 `grade-verified.log` 记录了 2026-12-04 在独立副本中的评分结果。13 个用例的结果检查和输出检查均为 `OK`，总分为 `130/130`。以下用例可进一步核对异常路径、进程树和资源回收。

| 原始日志 | 观察与结论 |
|---|---|
| `hello-verified.log` | PID 为 2 的用户程序输出 `hello pass.`，退出后通过内存回收检查。 |
| `grade-divzero.log` | RISC-V 除零用例打印 `value is -1.`，对应改用 `divw` 后的验证结果。 |
| `grade-faultread.log`、`grade-faultreadkernel.log` | 两个读取用例均记录 `cause=0x0d`，即读缺页异常。内核结束用户进程后通过内存回收检查。 |
| `grade-testbss.log` | BSS 初值检查通过，随后用例主动越界写入，触发 `cause=0x0f` 的写缺页异常。它也解释了编译时出现的 `-Warray-bounds` 警告。 |
| `grade-forktest.log`、`forktree-verified.log` | 批量创建用例打印 `forktest pass.`，多代进程树用例运行完毕。两次均打印 `init check memory pass.`。 |
| `waitkill-verified.log` | 输出 `kill parent ok.` 和 `kill child1 ok.`，所有用户进程退出，内存回收检查通过。 |

`grade-badsegment.log` 中的 `FAIL: T.T` 来自 `user/badsegment.c` 主动调用的 `panic`。该旧用例的 TSS 指令在 RISC-V 源码中已注释，评分脚本检查其启动和结束后的回收。日志末尾的 `all processes finished` 来自 `init_main` 的关机收尾。

## 六、实验总结与收获

### 对操作系统的理解

| OS 原理 | 在本实验中的体现 |
|---|---|
| 特权级与受控入口 | U 态以 `ecall` 请求服务。架构记录异常原因和返回地址，内核保存通用寄存器与两种栈的现场，并检查调用号和用户参数。 |
| 虚拟内存与地址隔离 | VMA 描述合法区域和访问权限，PTE 保存实际映射及硬件权限。`exec` 建立新映像，`fork` 复制映像，切换进程时 `proc_run` 更新 `satp` 并刷新 TLB。 |
| 进程控制块与上下文切换 | PCB 管理 PID、父子关系、地址空间和状态。`switch_to` 保存内核调用约定中的被调用者保存寄存器，陷入返回所需的用户现场由独立的 `trapframe` 保存。 |
| 调度与睡眠唤醒 | 可运行进程由调度器选取。`yield` 通过 `need_resched` 请求调度，`wait` 通过睡眠状态等待子进程退出，退出方与等待方需要对状态发布和唤醒保持一致。 |
| 两阶段资源回收 | `exit` 释放用户资源并保存退出码。进程仍在内核栈上执行退出逻辑，因此由等待方在其成为僵尸后释放内核栈和 PCB。 |

本实验尚未覆盖基于文件系统的程序装载和文件描述符继承、文件页缓存与按需调页、多核调度和跨核 TLB 一致性。这些机制分别关系到进程如何共享内核对象、按需取得页面，以及多个 CPU 如何并行调度和维护地址空间状态。

### AI 协作开发的经验

模块提示词应先写清目标文件和现有接口，再给出可观察的验收条件。系统调用可用调用号、参数位置和 `epc` 的推进量核对，进程创建和退出可用 PID、退出码和回收前后的页数核对。对于异常和上下文切换，应同时检查汇编、CSR 和实际控制流。排错记录最好保存最小复现命令、原始输出、修改前后的代码或提示词，以及复测结果，便于区分代码问题、工具链差异和调试连接状态。
