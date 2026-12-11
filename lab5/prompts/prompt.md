# Lab 5 用户进程管理提示词

本文件依据 riscv64-ucore 实验指导书的标准四段式结构整理，包含四个功能模块、双 GDB 调试分支和两项扩展练习。实现提示词以实验框架为起点，接口和验收条件可对照本项目源码与测试。调试分支和扩展练习的交付物分别是调试记录和设计分析。运行结果见 [实验报告](../report.md)。

## 一、用户态系统调用功能

负责人为 2513333-张翌辰。

~~~~markdown
[PROMPT]
**任务**　在 kern/trap/trap.c 中接入用户态 ecall，在 kern/syscall/syscall.c 中完成分发和系统调用封装。核对 kern/trap/trapentry.S 中用户栈与内核栈的保存和恢复，以及 user/libs/syscall.c 中与内核一致的寄存器约定。
**操作要求**　在项目的实际文件中补全相应实现，保留既有中断分支、公开接口和实验标记。仅修正影响该调用链的问题，保留工具与评分测试。允许模块内部使用 static 辅助函数。
**输出要求**　说明涉及的文件、各层寄存器约定和异常返回顺序。运行 hello、badarg 以及评分中的系统调用自检，报告实际结果。

[RELY]
- libs/unistd.h 中的调用号为 SYS_exit=1、SYS_fork=2、SYS_wait=3、SYS_exec=4、SYS_yield=10、SYS_kill=12、SYS_getpid=18、SYS_putc=30、SYS_pgdir=31。
- kern/trap/trap.h 中 struct trapframe 包含 gpr、status、epc、tval 和 cause。gpr 中的 a0 是调用号及返回值，a1–a5 是最多五个参数，sp 是陷入前的栈指针。
- 使用 current、current->tf、CAUSE_USER_ECALL、SSTATUS_SPP、REGBYTES 和 -E_INVAL。可调用 do_exit、do_fork、do_wait、do_execve、do_yield、do_kill、cputchar、print_pgdir。由 do_wait、do_execve 按实际读写用途校验用户指针。

[GUARANTEE]
主要接口位于 kern/trap/trap.c 和 kern/syscall/syscall.c。

```c
void exception_handler(struct trapframe *tf);
void syscall(void);
static int sys_exit(uint64_t a[]);
static int sys_fork(uint64_t a[]);
static int sys_wait(uint64_t a[]);
static int sys_exec(uint64_t a[]);
static int sys_yield(uint64_t a[]);
static int sys_kill(uint64_t a[]);
static int sys_getpid(uint64_t a[]);
static int sys_putc(uint64_t a[]);
static int sys_pgdir(uint64_t a[]);
```

核对 SAVE_ALL、RESTORE_ALL 与 __alltraps、__trapret 的帧布局。若用户封装仍使用可变参数，调整 user/libs/syscall.c 的内部封装以显式传入五个 RV64 参数，保留用户库的公开函数签名。

[SPECIFICATION]
### exception_handler
**Pre-Condition**　tf 指向本次异常帧，trap 已把其登记为当前进程的陷入现场。
**Post-Condition**　用户 ecall 的返回地址推进到下一条指令，调用结果登记到本次异常帧。
**Case 1**　cause 为 CAUSE_USER_ECALL 时将 epc 加 4 并调用 syscall。
**Case 2**　其他异常沿用对应的异常处理路径。时钟中断和 S 态异常保留各自的处理语义。

### syscall
**Pre-Condition**　current->tf 有效，参数已按实验 ABI 保存。
**Post-Condition**　能返回的系统调用将结果写到 a0，由异常返回恢复至用户态。
**Case 1**　调用号在表范围内且表项有效时，取 a1–a5 调用对应封装。
**Case 2**　调用号越界或表项为空时，返回 -E_INVAL。

### sys_* 封装
**Pre-Condition**　a 指向内核中的参数数组，数组中的用户地址仍需按用途检验。
**Post-Condition**　exit、fork、wait、exec、yield、kill 将参数及返回语义交给对应 do_* 入口。fork 使用当前用户栈和异常帧。getpid 返回当前 PID，putc 输出一个字符，pgdir 打印页表，后二者成功时返回 0。

### SAVE_ALL 与 RESTORE_ALL
**Pre-Condition**　U 态运行期间 sscratch 保存内核栈顶，S 态期间约定为 0。
**Post-Condition**　U 态陷入在内核栈建立 trapframe，S 态陷入继续使用内核栈。返回前恢复 sepc、sstatus 和通用寄存器，最后恢复 sp。回 U 态时把内核栈顶写回 sscratch，回 S 态时使其为 0，再经 sret 恢复执行。
**Requirements**　汇编槽位必须与 C 的 trapframe 布局一致。用户封装应把 a0 声明为输入和输出，按 RV64 宽度传递参数，未使用参数显式补零。
~~~~

## 二、创建并加载第一个用户进程

负责人为 2513333-张翌辰。

~~~~markdown
[PROMPT]
**任务**　在 kern/process/proc.c 中完善初始进程、内核线程、首个用户程序加载以及 init 的等待收尾。让镜像内嵌的默认 hello 程序通过公共 trap 返回路径进入 U 态。
**操作要求**　在实际文件中补全实验位置，保留 KERNEL_EXECVE、KERNEL_EXECVE2 和评分通过 TEST 选择程序的机制。与模块三共用 do_fork，与模块四共用 do_wait 和 do_exit。
**输出要求**　给出从 proc_init 到用户入口的调用链和加载失败的资源处理，报告 hello 与 testbss 的实测结果。

[RELY]
- kern/process/proc.h 中 proc_struct 的相关字段为 pid、state、kstack、mm、pgdir、context、tf、parent 和 cptr。启动线程使用 boot_pgdir_pa。
- 用 libs/elf.h 中的 elfhdr、proghdr、ELF_MAGIC、ELF_PT_LOAD 与 ELF_PF_R/W/X，配合 PTE_U/R/W/X、VM_READ/WRITE/EXEC/STACK、PGSIZE、USTACKTOP、USTACKSIZE。
- 可依赖 mm_create、setup_pgdir、mm_map、pgdir_alloc_page、exit_mmap、put_pgdir、mm_destroy、copy_from_user、user_mem_check、mm_count_inc/dec、set_proc_name、flush_tlb、forkrets 和 schedule。异常返回使用 SSTATUS_SPP、SSTATUS_SPIE、SSTATUS_SIE。

[GUARANTEE]
在 kern/process/proc.c 补全或完善下列接口。

```c
static struct proc_struct *alloc_proc(void);
void proc_init(void);
int kernel_thread(int (*fn)(void *), void *arg, uint32_t clone_flags);
static int init_main(void *arg);
static int user_main(void *arg);
static int kernel_execve(const char *name, unsigned char *binary, size_t size);
int do_execve(const char *name, size_t len, unsigned char *binary, size_t size);
static int load_icode(unsigned char *binary, size_t size);
int do_wait(int pid, int *code_store);
```

[SPECIFICATION]
### alloc_proc、proc_init 与 kernel_thread
**Pre-Condition**　物理内存、内核堆和启动页表可用，启动时尚未建立 idleproc 与 initproc。
**Post-Condition**　alloc_proc 返回已初始化的 PROC_UNINIT PCB，默认使用启动页表，分配失败时返回 NULL。proc_init 建立 PID 0 的 idleproc 和 PID 1 的 initproc。kernel_thread 根据 fn、arg 构造可在 S 态开始执行的上下文，交由 do_fork 创建，返回 PID 或错误码。

### init_main、user_main 与 do_wait
**Pre-Condition**　initproc 已被调度，用户程序 ELF 已随镜像载入，已有调度和父子关系管理。
**Post-Condition**　init_main 创建运行 user_main 的子线程，并通过 do_wait 回收随后退出的子进程。user_main 选取默认 ELF 或测试指定的 ELF 并进入 kernel_execve。所有用户进程回收后，init_main 校验进程数、空闲页和堆分配量。
**Case 1**　存在匹配的僵尸进程时，do_wait 可选地写回退出码，并回收其 PCB 和内核栈。
**Case 2**　存在匹配但尚未退出的子进程时睡眠，唤醒后重查。找不到匹配子进程时返回 -E_BAD_PROC。非空的退出码目的地址必须预先检验。

### kernel_execve 与 do_execve
**Pre-Condition**　kernel_execve 从持有有效内核栈的当前线程出发。do_execve 接收的名字和 ELF 数据可能位于旧用户地址空间。
**Post-Condition**　成功时保留当前 PID 并替换程序映像。由内核启动时在内核栈顶建立 trapframe，借助 forkrets 和 __trapret 执行 sret。
**Case 1**　参数错误时返回对应错误。涉及旧用户空间时，先检查并保存随后仍要使用的输入，再切换到启动页表并按引用计数回收旧空间。
**Case 2**　新映像装载失败且旧映像已释放时，转入实验现有的进程退出路径。

### load_icode
**Pre-Condition**　当前进程没有用户 mm，输入缓冲区及其有效长度可供读取。
**Post-Condition**　为 ELF 可装载段建立按权限映射的用户页面，文件数据正确拷贝，BSS 清零，用户栈底部保留未映射的保护页。安装新页表后刷新 TLB，并保证指令取用能看到新写入的内容。trapframe 的 epc 为 ELF 入口，sp 为 USTACKTOP，SPP 清零、SPIE 置位，当前 SIE 保持关闭，直至执行 sret。
**Case 1**　ELF 头、程序头表、段边界或入口权限不合法时报告装载错误。
**Case 2**　页表、VMA 或物理页分配失败时，释放本次已分配的页和地址空间元数据。
~~~~

## 三、复制用户进程

负责人为 2514195-郝春捷。

~~~~markdown
[PROMPT]
**任务**　修改 kern/process/proc.c、kern/mm/vmm.c 和 kern/mm/pmm.c，完成 do_fork、copy_mm、dup_mmap 和 copy_range，形成从进程对象到用户页映像的完整复制路径。
**操作要求**　在实际文件中补全实验位置，保留调度接口、进程树约定和页管理接口。沿用普通 fork 的立即复制语义，与扩展练习的 COW 设计独立验证。
**输出要求**　说明父子返回值、权限继承和失败时的释放责任，运行 exit、forktest 及 init 的内存回收检查。

[RELY]
- libs/unistd.h 中 CLONE_VM=0x00000100。PCB 关系由 parent、cptr、optr、yptr 表示，context 保存调度现场，tf 保存陷入现场。
- 可用 alloc_proc、setup_kstack、put_kstack、get_pid、hash_proc、set_links、wakeup_proc、local_intr_save/restore、mm_create、setup_pgdir、mm_count_inc、lock_mm/unlock_mm。
- VMA 提供 vm_start、vm_end、vm_flags。使用 mm_map、get_pte、pte2page、alloc_page、page2kva、page_insert、free_page、exit_mmap、put_pgdir、mm_destroy，以及 PGSIZE、PTE_V、PTE_USER、USER_ACCESS。page_insert 负责对成功插入的映射维护页面引用。

[GUARANTEE]

```c
int do_fork(uint32_t clone_flags, uintptr_t stack, struct trapframe *tf);
static int copy_mm(uint32_t clone_flags, struct proc_struct *proc);
static void copy_thread(struct proc_struct *proc, uintptr_t esp, struct trapframe *tf);
int dup_mmap(struct mm_struct *to, struct mm_struct *from);
int copy_range(pde_t *to, pde_t *from, uintptr_t start, uintptr_t end, bool share);
```

[SPECIFICATION]
### do_fork 与 copy_thread
**Pre-Condition**　current 为父进程，tf 描述可复用的执行现场。系统调用路径已推进 epc。
**Post-Condition**　子进程拥有自己的 PCB、内核栈和可调度现场，登记到进程树及 PID 索引后才成为可运行。父进程得到子 PID，子进程通过 copy_thread 设置的 a0 得到 0，并从复制的 epc 恢复。
**Case 1**　达到进程数上限时返回 -E_NO_FREE_PROC。创建途中资源不足时，返回对应错误并释放已分配资源。
**Requirements**　保护 PID 分配和进程登记的临界区，确保调度器只能看到构造完成的子进程。

### copy_mm
**Pre-Condition**　子 PCB 已初始化，尚未登记到进程表。
**Post-Condition**　成功后子进程的 mm、pgdir 和引用计数匹配其复制方式。
**Case 1**　父进程没有用户 mm 时沿用启动地址空间。
**Case 2**　CLONE_VM 置位时共享父 mm 并增加引用。
**Case 3**　普通 fork 创建独立 mm 和页表，并复制父进程的 VMA 与用户映射。失败时清理部分构造的地址空间。

### dup_mmap 与 copy_range
**Pre-Condition**　源 VMA 和页表有效。copy_range 接收页对齐的合法用户半开区间 [start, end)。
**Post-Condition**　dup_mmap 保留每段 VMA 的区间及权限。copy_range 保留已映射叶子页的用户权限，跳过未映射页。普通复制为每个有效源页分配独立物理页并复制整页内容。
**Case 1**　share 为 false 时走独立页路径。share 为 true 时遵循接口已有的共享映射语义，按映射维护引用计数。普通 fork 的调用使用 false。
**Case 2**　分配或插入映射失败时返回错误。若新页尚未交给目标页表，由当前层释放，已成功映射的页由调用方统一回收。
~~~~

## 四、进程退出、让出与终止

负责人为 2514195-郝春捷。

~~~~markdown
[PROMPT]
**任务**　在 kern/process/proc.c 中补全 do_exit、do_yield、do_kill，并核对 do_wait 与其配合。检查 kern/trap/trap.c 中返回 U 态前对退出标志和调度请求的处理。
**操作要求**　在实际文件的实验位置完成实现，保留 proc_struct 的状态、进程树和既有调度语义。复用模块二的 do_wait 接口。验证时使用原有用户用例和评分脚本。
**输出要求**　说明进程状态转换、地址空间与 PCB 的回收时机、退出请求的处理位置。报告 yield、exit、spin、badarg 和 forktest 的实际结果。

[RELY]
- kern/process/proc.h 中有 PROC_RUNNABLE、PROC_SLEEPING、PROC_ZOMBIE、PF_EXITING、WT_CHILD、WT_INTERRUPTED。PCB 的 exit_code、wait_state、flags、need_resched、parent、cptr、optr、yptr 分别保存退出信息、等待和调度状态与亲属关系。
- 使用 current、idleproc、initproc、boot_pgdir_pa 和 mm_count_dec。可依赖 find_proc、unhash_proc、remove_links、put_kstack、kfree、user_mem_check、wakeup_proc、schedule、exit_mmap、put_pgdir、mm_destroy、local_intr_save/restore。

[GUARANTEE]

```c
int do_exit(int error_code);
int do_wait(int pid, int *code_store);
int do_yield(void);
int do_kill(int pid);
```

[SPECIFICATION]
### do_exit
**Pre-Condition**　当前进程正在内核栈上执行退出路径。
**Post-Condition**　退出码已发布，当前进程为 PROC_ZOMBIE 并交出 CPU。用户地址空间按 mm 引用计数释放，PCB 和内核栈由等待方回收。
**Case 1**　普通进程切回启动页表，再释放最后一个引用所拥有的用户页和页表。通知等待子进程的父进程，把自己的子进程转交 initproc。移交已成为僵尸的子进程时按需唤醒 initproc。
**Case 2**　idleproc 或 initproc 进入退出路径时按实验规则报错。

### do_wait
**Pre-Condition**　当前进程可等待其进程树中的子进程。pid 为 0 表示任意子进程，非空 code_store 指向可写地址。
**Post-Condition**　成功回收一个目标进程后返回 0，若有输出指针则存入退出码。
**Case 1**　目标为僵尸时清除进程索引和关系链并释放内核栈、PCB。
**Case 2**　目标存在但尚未退出时进入 WT_CHILD 等待，唤醒后重查。收到退出请求时进入本进程的退出路径。
**Case 3**　无匹配子进程返回 -E_BAD_PROC。非空目的地址校验失败返回 -E_INVAL。
**Requirements**　查找、发布睡眠状态和收割关系链时保护相关临界区，避免丢失唤醒。

### do_yield
**Pre-Condition**　存在当前进程。
**Post-Condition**　设置 current->need_resched 并返回 0。返回用户态前由 trap 按既有机制进行调度检查。

### do_kill
**Pre-Condition**　输入为目标 PID。
**Post-Condition**　合法目标被标记 PF_EXITING，处于可中断等待时被唤醒，随后在既有检查点退出。
**Case 1**　目标不存在或属于受保护的进程时返回 -E_INVAL。
**Case 2**　目标已标记退出时返回 -E_KILLED。
~~~~

## 五、双 GDB 调试分支

~~~~markdown
[PROMPT]
**任务**　用客户机 GDB 和带符号的宿主 QEMU 观察 hello 的 getpid 从 ecall 到 sret 的过程。以真实断点、寄存器和调用栈为依据整理记录。
**操作要求**　检查当前实际构建的符号和指令地址。客户机分别停在 ecall、__alltraps、sret 和用户返回点，宿主观察 riscv_cpu_do_interrupt 与 helper_sret。记录用到的 QEMU 版本。
**输出要求**　交付实际命令、寄存器输出、宿主和客户机的调用栈及 TCG 路径说明。未观察到的字段标注为待验证。

[RELY]
- Makefile 的 debug 与 gdb 目标、bin/kernel、obj/__user_hello.out、user/libs/syscall.c、kern/trap/trapentry.S。
- SYS_getpid=18，U 态环境调用异常原因是 8，ecall 长 4 字节。QEMU 的实际符号与源码行号以该次运行的带符号二进制为准。

[GUARANTEE]
交付一组完整的调用实验记录，覆盖寄存器、特权级、返回地址与至少一次客户机及宿主调用栈观察。

[SPECIFICATION]
### 系统调用入口和返回
**Pre-Condition**　ucore 与 hello 调试符号已加载，客户机在目标 ecall 前停下。
**Post-Condition**　观察到调用号为 18，U 态 ecall 产生原因 8 并切到 S 态。sret 恢复 U 态，用户 PC 等于 ecall 地址加 4，a0 等于该次 hello 的 PID。
**Requirements**　分别说明 QEMU 翻译阶段生成的操作、宿主运行时的 helper、客户机内核分发和异常现场恢复的职责。优先用实测地址和调用栈解释。
~~~~

## 六、扩展练习一 · 写时复制设计

负责人为 2513191-陈大伟。

~~~~markdown
[PROMPT]
**任务**　根据当前立即复制的 fork 实现，为 uCore 写一份 COW 设计分析与验收用例。用状态表描述页面在 fork、写缺页、退出、替换映像与资源不足时的变化。
**操作要求**　核对 kern/mm/pmm.c、kern/mm/mmu.h、kern/mm/vmm.c、kern/process/proc.c 和 kern/trap/trap.c。当前交付范围是设计文档和验证计划。
**输出要求**　给出共享页权限、引用计数、TLB 刷新、内核向用户写入及失败回滚的约束，以父子读写隔离等正常行为作为验收依据。

[RELY]
- 普通 fork 的调用链为 do_fork → copy_mm → dup_mmap → copy_range。真实定义以 PTE_W、PTE_USER、PTE_SOFT、VM_WRITE 和页面引用计数相关接口为准。
- 现有页复制按 PTE_USER 过滤权限，设计软件标记时需核对该掩码。用户地址检查、do_wait 写入退出码以及回收旧 mm 的路径均涉及 COW 语义。

[GUARANTEE]
交付 COW 页面状态与转换表、一组可执行的功能验收用例，以及引用计数、权限和失败时的设计说明。

[SPECIFICATION]
### COW 状态与回归验收
**Pre-Condition**　父子有独立页表，能够分别管理用户叶子 PTE，映射引用可追踪。
**Post-Condition**　正常共享时私有写入互不影响，真正只读的页保持受保护，最后一个引用消失时回收物理页。
**Case 1**　原先可写的页在 fork 后成为只读共享页，写入时按引用状态拆分或恢复独占写权限。写缺页处理后重试原指令。
**Case 2**　退出、exec 或取消映射时准确释放对应引用，其他进程的映射仍可继续使用。
**Case 3**　资源不足时保持旧映射与引用计数一致，释放临时资源。内核向用户缓冲区写入时遵守同样的写入隔离要求。
**Requirements**　用多代 fork、父子先后退出、页面写隔离、只读页保护及故障回滚作为功能验收。列出哪些用例仍需实现后实测。
~~~~

## 七、扩展练习二 · 用户程序预加载时机

负责人为 2513191-陈大伟。

~~~~markdown
[PROMPT]
**任务**　阅读 Makefile、tools/user.ld 和 kern/process/proc.c，回答用户程序什么时候已在物理内存、什么时候得到可执行的用户虚拟映射，以及与通用操作系统加载程序的区别。
**操作要求**　沿真实构建产物和入口函数查证，核对 ELF 链接符号与运行时的加载顺序。
**输出要求**　用构建、启动和 exec 三个时刻组织答案，给出本项目的文件名、符号和函数依据。

[RELY]
Makefile 生成 obj/__user_hello.out，内核链接时以 --format=binary 引入 USER_BINS，镜像产物为 bin/ucore.img。KERNEL_EXECVE 使用 _binary_obj___user_hello_out_start 和 _binary_obj___user_hello_out_size，load_icode 解析 ELF 并设置页表和用户栈。

[GUARANTEE]
交付三阶段证据链和一段针对文件系统、页缓存与按需调页的比较。

[SPECIFICATION]
### 构建、物理装入与用户执行
**Pre-Condition**　以当前 QEMU 启动方式和默认 hello 镜像为例。
**Post-Condition**　解释 ELF 字节在构建时如何嵌入、镜像在启动时何时进入物理内存，以及运行时如何建立用户段和栈的虚拟映射。说明实验采用该设计与尚未引入完整文件系统的关系。
~~~~
