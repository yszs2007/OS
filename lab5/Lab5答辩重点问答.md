# Lab5 答辩重点问答

本文按当前 `lab5新` 实际代码整理。每题先给可直接口述的回答，再列容易被追问的细节。

**先确认版本：当前基础代码通过 make grade（130/130），但没有实现 COW 扩展；没有名为 exec_user_return 的函数。不能把下面的 COW 设计回答说成当前已经完成的实现。**

## 1．四个常问的进程系统调用是什么？

**口述：exit 结束当前进程；fork 创建子进程；exec 替换当前进程的程序；wait 等待并回收子进程。**

| 操作 | 核心效果 | 返回情况 |
|---|---|---|
| exit | 释放地址空间，成为僵尸，等待父进程回收 | 成功后不返回原进程执行流 |
| fork | 创建 PCB、内核栈和子进程地址空间 | 父进程得到子 PID，子进程得到0，失败为负错误码 |
| exec | 保留当前进程身份，换掉程序和用户执行现场 | 成功后执行新程序，不回旧程序的调用点 |
| wait | 等待指定或任意子进程，回收僵尸资源 | 本实验成功返回0；与 Linux wait 返回 PID 的接口不同 |

**这里的“四个”是常问的四个进程操作，不表示总共只有四种系统调用。** 本项目还有 yield、kill、getpid、putc、pgdir。

当前用户库直接提供 exit、fork、wait/waitpid；内核有 SYS_exec 和 sys_exec，但当前用户库没有现成的 execve 包装函数。首次加载用户程序使用内核的 kernel_execve，不能照搬 Linux 的 `execve(path, argv, envp)` 参数解释本实验。

## 2．这四个函数的调用链是什么？

共同入口：

```text
用户接口 → 用户库 sys_* → ecall
→ __alltraps / SAVE_ALL → trap → exception_handler
→ 内核 syscall → 系统调用表 → 内核 sys_* → do_*
```

四条具体路径：

```text
exit → 用户 sys_exit → ecall → 内核 sys_exit → do_exit
fork → 用户 sys_fork → ecall → 内核 sys_fork → do_fork
wait/waitpid → 用户 sys_wait → ecall → 内核 sys_wait → do_wait
SYS_exec 请求 → ecall → 内核 sys_exec → do_execve → load_icode
```

注意用户 sys_fork 和内核 sys_fork 同名，但在不同程序中。前者打包参数发请求，后者解析参数并调用内核实现。

## 3．syscall、sys_*、do_* 分别干什么？

**口述：syscall 负责统一分发，sys_* 负责把系统调用参数转成内部接口参数，do_* 负责真正完成进程操作。**

本实验自己的 ABI 是：`a0` 放系统调用号，`a1～a5` 放最多五个参数，返回值写回 `a0`。不能套用 Linux RISC-V 用 a7 放系统调用号的约定。

内核从 `current->tf` 取参数，检查调用号是否越界、表项是否为空；非法请求返回 `-E_INVAL`。用户 ecall 的异常处理先让 `tf->epc += 4`，防止返回后再次执行同一条 ecall。

| 内核入口 | 当前实现 |
|---|---|
| sys_exit | 调 do_exit，参数是退出码 |
| sys_fork | 调 do_fork，普通复制地址空间，传入用户 sp 和当前 trapframe |
| sys_wait | 调 do_wait，传 PID 和退出码存储地址 |
| sys_exec | 调 do_execve，传程序名、名字长度、ELF 内存地址和大小 |
| sys_yield | 调 do_yield，设置 need_resched |
| sys_kill | 调 do_kill，标记目标退出，必要时唤醒 |
| sys_getpid | 返回 current->pid |
| sys_putc | 调 cputchar 输出字符 |
| sys_pgdir | 调 print_pgdir 打印当前页表 |

源码：`kern/syscall/syscall.c`、`user/libs/syscall.c`、`libs/unistd.h`。

## 4．kernel_execve 的作用和实现思路是什么？

**口述：它是内核启动用户程序的入口，把一个已经可调度的内核线程变成运行用户代码的进程。先准备 trapframe，再调用 do_execve 加载程序，最后走异常返回路径进入用户态。**

当前实现：

```text
在当前内核栈顶部安排 current->tf
→ do_execve(name, strlen(name), binary, size)
→ 加载成功后 forkrets(current->tf)
→ __trapret → RESTORE_ALL → sret → 用户程序入口
```

不是新建另一个 PID；正在执行 user_main 的那个进程被装上用户地址空间和用户执行现场。

本版本在 S 模式中直接调用 do_execve，不用 S 模式 ecall 冒充用户系统调用。用户 ecall 与 SBI ecall 的发起模式、接收者不同。

## 5．do_execve 具体做哪些事？

**口述：它负责更换当前进程的程序映像，处理旧地址空间，调用 load_icode 建立新地址空间，并更新进程名称。**

按当前代码顺序：

1. 将程序名限制到 PROC_NAME_LEN，并安全复制到内核缓冲区。
2. 如果原进程已有用户 mm，先校验 ELF 缓冲区并复制到内核，避免释放旧地址空间后源数据失效。
3. 切到启动内核页表并刷新 TLB，解除 current 与旧 mm 的关联。
4. 旧 mm 引用计数减一；为0才执行 exit_mmap、put_pgdir、mm_destroy。
5. 调用 load_icode，释放临时 ELF 副本，成功后设置进程名。

**为什么先切内核页表再释放旧页表？** 防止 CPU 仍用已经回收的页表做地址翻译。

**失败怎么办？** 当前代码在真正加载失败时调用 do_exit，不保证恢复已销毁的旧程序。参数校验阶段的错误则可直接返回。

**成功时 do_execve 也会返回0，为什么说 exec 不返回？** 内核内部函数可以返回给返回路径，但恢复的是新程序现场，不是旧程序的用户调用点。

## 6．load_icode 具体干了什么？

**口述：把内存中的 ELF 可执行文件装成一个能执行的用户地址空间，并构造用户入口现场。**

```text
校验 ELF 文件头和程序头范围
→ mm_create 建 mm
→ setup_pgdir 建页表并保留内核映射
→ 遍历 PT_LOAD 段，建立 VMA 和物理页映射
→ 按 ELF 权限设置 PTE_U/R/W/X
→ 拷贝文件数据，清零 BSS
→ 检查入口处可执行
→ 建用户栈并留底部保护页
→ 设置 mm 引用计数和 current->mm/pgdir
→ 写 satp，刷新 TLB，执行 fence.i
→ 初始化 trapframe
```

trapframe 中，`epc=ELF入口`，`sp=USTACKTOP`，SPP清0、SPIE置1、SIE清0；本版本也保留 SUM 供内核受控访问用户数据。

**BSS 为什么清零？** ELF 的 p_memsz 可能大于 p_filesz，多出来的是没有文件内容的内存区域，未显式初始化的全局/静态变量应为0。

**VMA 和 PTE 的区别？** VMA描述合法范围与逻辑权限；PTE记录实际映射及硬件访问权限。只有VMA不等于已经有物理页。

## 7．sret 具体怎么实现返回？不能只回答 SPP

**口述：软件先恢复页表之外的用户执行现场、返回地址和状态，再由 sret 完成架构规定的特权级与中断状态切换，并跳到 sepc。单独设置 SPP 不能完成整个返回过程。**

当前软件返回路径：

```text
forkrets(tf)：把 sp 切到指定 trapframe
→ __trapret
→ RESTORE_ALL：恢复 sstatus、sepc，安排 sscratch，恢复通用寄存器，最后恢复 sp
→ sret
```

具体追问：

- **为什么最后恢复 sp？** 恢复其他寄存器时还要用内核 sp 定位 trapframe；提前换成用户 sp 就无法继续正确取现场。
- **sscratch 存什么？** 返回U模式前设为该进程内核栈顶部，供下次用户陷入时换栈；返回S模式时设为0，供入口识别内核陷入。
- **谁切页表？** load_icode 和 proc_run 等软件路径写 satp 并刷新TLB；sret自身不会切换页表。
- **谁恢复 a0、sp 等通用寄存器？** RESTORE_ALL。sret本身不负责恢复全部通用寄存器。
- **scause、stval 为什么不恢复？** 它们是本次异常的诊断信息，不是继续用户计算所必需的执行现场；下一次异常会更新。
- **正常系统调用返回哪里？** ecall 下一条指令；首次 exec 返回哪里？新ELF入口。

sret 的基本架构效果是按 SPP 选择返回模式、PC取sepc、SIE取SPIE，再将SPIE置1、SPP清0。这些动作与软件恢复寄存器共同完成返回。[RISC-V 特权级规范](https://docs.riscv.org/reference/isa/priv/supervisor.html)

## 8．exec_user_return 是什么？你这个项目有吗？

**当前代码中不存在这个函数名。不能说自己通过它进入用户态。**

如果助教使用了另一个版本的名字，可以回答：“我这个版本用 forkrets、__trapret 和 RESTORE_ALL 完成同类的现场恢复工作，再执行 sret。我可以沿这条实际调用链解释。”

若要求解释另一个版本的 exec_user_return，每一行仍需看那个版本源码，不能仅根据函数名推断它是否切页表、换栈或恢复寄存器。

## 9．Lab4 和 Lab5 的 init_main 有什么区别？

**口述：Lab4主要验证内核线程能创建并切换运行；Lab5的init_main负责启动用户程序，并等待、回收全部用户进程。**

| 项目 | 当前 Lab4 | 当前 Lab5 |
|---|---|---|
| init_main 主体 | 打印PID、名称和问候消息 | 创建 user_main，然后循环 do_wait |
| 用户程序 | 尚未真正启动用户程序 | user_main 经 kernel_execve 装入 hello 或选定测试 |
| 用户地址空间 | 内核线程 mm 为 NULL | 用户程序拥有 mm 和页表 |
| 退出收尾 | 当前Lab4的 do_exit 以 panic 示意结束 | 有 exit、wait、孤儿收养和资源回收 |
| 验证结果 | 看内核线程是否执行 | 看用户执行、系统调用及回收检查 |

本版本 Lab5 的 init_main 最后打印 `all user-mode processes have quit.` 和 `init check memory pass.`，随后通过 panic 收尾，panic 路径调用 SBI 关机。

## 10．Lab4、Lab5 的进程管理区别？

**口述：Lab4建立进程管理骨架，Lab5把用户地址空间、系统调用和完整退出等待机制接起来。**

Lab4重点是 PCB 初始化、内核栈、内核线程、上下文切换和调度。Lab5新增或完善：

1. fork 时复制或按 CLONE_VM 共享 mm。
2. exec 建用户程序现场，真正进入 U 模式。
3. 用户态 ecall 进入内核并返回。
4. 父子兄弟关系、退出码、等待原因、PF_EXITING。
5. exit 变僵尸、wait 回收，孤儿交给 initproc。
6. 用户时钟中断触发调度请求，支持抢占运行中的用户进程。

不是“Lab4完全没有进程结构”；同一套 proc_struct 在Lab5承担了更完整的进程语义。

## 11．fork 怎么创建子进程？为什么父子返回值不同？

**口述：do_fork 分配 PCB 和内核栈，准备地址空间，复制 trapframe，分配 PID 并建立父子关系，最后设为可运行。**

```text
alloc_proc → setup_kstack → copy_mm → copy_thread
→ get_pid → hash_proc → set_links → wakeup_proc
```

父进程从内核 sys_fork 的返回值得到子PID，写回父 trapframe 的a0；copy_thread把子 trapframe 的a0置0。两者恢复到同一条 ecall 之后，但寄存器值和地址空间分别属于各自进程。

`CLONE_VM` 是共享同一个 mm；普通fork是各有独立 mm。**COW则是独立mm和页表暂时共享物理数据页，不能与CLONE_VM混为一谈。**

## 12．exit、wait、kill、yield 容易被追问什么？

**exit：** 先切到内核页表，释放不再使用的mm，再记录退出码、设PROC_ZOMBIE，唤醒等待父进程，将孩子交给initproc，然后调度。不能在自己的内核栈上执行时就把该栈释放。

**wait：** 检查退出码存储指针权限；扫描指定或任意子进程。找到僵尸则回收哈希/进程/亲属链接、内核栈和PCB；有孩子但未退出则睡眠等待；没有匹配孩子则返回错误。

**kill：** 本版本设置PF_EXITING，必要时唤醒可中断等待的进程，目标在安全的检查点进入do_exit。不是让调用者直接释放另一个正在运行的进程。

**yield：** 设置need_resched；从用户陷入返回路径检查该标志并调度。不是直接将当前进程变成僵尸或睡眠。

## 13．COW 是什么？当前代码实现了吗？

**口述：COW是写时复制，fork时先让父子共享物理页，写入时才给写入者复制一页，从而减少立即复制的时间和内存开销。**

**当前没有实现。** 当前 `dup_mmap → copy_range(..., share=0)` 会分配新页并 memcpy 整页。下面第14～18题是可实施的设计方案，不是已完成代码。

## 14．COW 具体需要怎么实现？

可分为 fork、写缺页和释放三条路径：

**fork路径：** 父子使用独立页表；对于原本可写的用户叶子PTE，父子都清PTE_W、置PTE_COW，指向同一个物理页，引用计数增加。原本真正只读的代码页可共享，但不能错误标成“写后可恢复”的COW页。父页表改权限后刷新相关TLB。

**写缺页路径：** 根据scause确认写页故障，stval定位故障地址；检查地址/VMA/PTE合法并确认COW标志。若物理页还有多个共享引用，分配新页、复制内容、更新当前进程PTE并减少旧页引用；若引用已为1，可直接恢复写权限。最后清COW标志、刷新TLB。

**释放路径：** exit、exec、unmap和fork失败回滚都要减少共享页引用，只在引用为0时释放物理页。引用计数表示有效映射等所有权关系，不能只按“父子两个进程”硬编码。

**缺页处理成功后不要给epc加4。** 原写指令还没完成，应重试它；ecall才跳过已处理的请求指令。

## 15．COW 位放在哪里？为什么不能只判断 PTE_W=0？

**设计选择：在RISC-V叶子PTE的RSW软件保留位中选一位，例如 `#define PTE_COW (1UL << 8)`，即0x100。** 这不是当前项目已经存在的宏；现有 `PTE_SOFT=0x300` 覆盖第8、9位，可据此分配。

硬件不会因为RSW标志就自动复制页面；软件靠清PTE_W让写入触发异常，再由缺页处理识别PTE_COW。

不能只看PTE_W=0，因为只读代码页也没有写权限。必须区分“本来就不允许写”和“逻辑上可写、暂时因共享而只读”。COW时VMA可以保留VM_WRITE，PTE暂时清W。

## 16．COW 页表空缺、权限和掩码怎么处理？

| 情况 | 处理思路 |
|---|---|
| get_pte返回NULL | 对应中间页表不存在，先判断合法性，不能解引用空指针 |
| PTE_V=0 | 当前页没有有效映射，不能当成共享页直接复制 |
| 写缺页但没有COW标志 | 可能是真正越权写，应按错误处理 |
| 合法VMA内尚未分配物理页 | 只有实现了按需分配才走相应分支，不能把它冒充COW |
| 保护页/非法地址 | 拒绝访问，不能借缺页处理给它分配可写页 |
| 父页表仍缓存旧W权限 | 必须刷新TLB，否则父进程可能绕过COW继续写共享页 |

**本项目特有陷阱：** `copy_range` 复制权限使用 `*ptep & PTE_USER`，而PTE_USER不包含第8位。若新增COW位而仍用这个掩码，会把COW标记丢掉；必须同时审查复制、插入、更新映射时使用的权限掩码。

伪代码中的状态变化：

```c
/* 仅示意，不是当前已实现的代码 */
if (old_pte & PTE_W)
    shared_pte = (old_pte & ~PTE_W) | PTE_COW;
/* 若原本就是COW，继续保留COW；若真正只读，不升级成可写页。 */
```

## 17．COW 中父子进程关系如何管理？父进程退出怎么办？

**口述：进程亲属关系用PCB管理，页面共享关系用PTE和物理页引用计数管理，两者分开。父进程退出不代表共享页一定可以释放。**

PCB的parent记录父进程，cptr指向孩子链表，optr/yptr连接兄弟；这些由set_links和remove_links维护。父进程退出时，尚存活的孩子交给initproc，不是全部杀死。

父进程取消共享页映射时减引用，子进程仍映射该页则页继续存在；子进程写页触发COW后有独立副本。父子谁先写、谁先退出，都必须保持相同的内存隔离语义。

## 18．COW 还有哪些深层坑？

1. **内核给用户写数据也可能碰到COW。** 比如wait写退出码、copy_to_user写用户缓冲区，不能只处理U模式的写故障。可在复制前显式拆分COW，或让受控的S模式写故障进入正确处理，不能把所有内核异常都当COW。
2. **不能通过内核直接映射偷偷修改共享物理页。** 这种写法可能绕过用户PTE的只读保护，需先保证当前写入者拥有独立可写副本。
3. **多次fork仍要保留COW标志并增加引用。** 已是COW的页面不应因为W=0就被当成普通只读页。
4. **分配新页失败不能先破坏原映射。** 保留原PTE/引用关系，按错误策略结束本次操作或进程。
5. **失败回滚不能泄漏页或重复减引用。** 必要时还要恢复已修改的父PTE权限；也可保留可正确处理的单引用COW状态。
6. **单核也有并发交错。** 引用和映射更新需要保护；多核还需锁、原子操作及跨核TLB一致性。

建议测试：父子分别写同一页互不影响；父先退出子继续读写；子先退出父恢复写；多次fork；只读代码写入仍失败；wait向COW用户缓冲区写退出码；内存不足与失败回滚。

RSW标记、引用计数以及内核copyout也要处理COW的设计可参考 [MIT COW 实验](https://pdos.csail.mit.edu/6.1810/2025/labs/cow.html)。它是外部设计参考，不是本项目实现完成的证据。

## 19．内核 printf 与用户态 printf 有什么不同？

**口述：格式化输出不必依赖glibc；普通Linux程序的printf由libc提供，而本实验自己实现cprintf和格式化代码。内核可以直接调用控制台/SBI接口，用户程序必须通过系统调用请求内核输出。**

当前内核输出链：

```text
内核 cprintf → vcprintf → vprintfmt
→ 内核 cputch → cons_putc → sbi_console_putchar
→ SBI ecall（S模式请求M模式固件）→ 控制台
```

当前用户输出链：

```text
用户 cprintf → vcprintf → vprintfmt
→ 用户 cputch → 用户 sys_putc → 用户 ecall（U→S）
→ 内核 syscall → 内核 sys_putc → cputchar → cons_putc
→ sbi_console_putchar → SBI/固件输出
```

两层ecall不要混淆：用户调用请求ucore服务；内核调用SBI请求OpenSBI服务。本项目SBI约定与用户系统调用ABI也不同。

当前用户cprintf链接的是项目提供的用户库，不是glibc。普通Linux的printf通常还涉及FILE缓冲、write系统调用和内核驱动；本实验用户输出主要是逐字符SYS_putc。

核查文件：`kern/libs/stdio.c`、`user/libs/stdio.c`、`libs/printfmt.c`、`kern/driver/console.c`、`libs/sbi.h`。本次没有找到用户提及的Lab1《从SBI到stdio》原文件，以上根据当前可核查源码说明，不冒称逐字摘自该文件。

## 20．Challenge 2：用户程序什么时候已经在内存中？与普通系统有什么区别？

**口述：本实验在构建时就把用户ELF作为二进制数据链接进内核镜像，随内核一起被加载进物理内存。exec时再解析这份ELF，复制段并建立用户虚拟地址映射；不是到exec时才从磁盘文件系统寻找程序。**

Makefile先编译用户程序为 `obj/__user_hello.out` 等文件，再在链接内核时使用 `--format=binary $(USER_BINS)`。链接器生成 `_binary_obj___user_hello_out_start` 和 `_size` 等符号，KERNEL_EXECVE宏据此取得ELF地址和长度。

必须分清三个时刻：编译时形成内核镜像中的ELF数据；QEMU启动时随镜像载入物理内存；load_icode时才构建供该进程执行的用户页表、段和栈。

普通操作系统的可执行文件一般存在文件系统，exec读取元数据并建立新进程映像；实际页面可以按需调入，也可能命中页缓存，不一定立即把全部文件复制进内存。本实验这样安排是为了在尚无完整文件系统和加载机制时，先研究用户进程与系统调用。

## 21．三终端调试如果没时间演示，怎么回答？

**如实说明哪些已经实测、哪些还未现场完成，并展示已有证据。不能仅凭“报告里有”宣称某项已完成。**

可说明：终端1运行带符号QEMU；终端2调试宿主QEMU源码；终端3通过远程接口调试客户机ucore。先让客户机停在ecall/sret前，再让QEMU源码断点捕获模拟过程。

可展示当前实测的getpid例子：调用前a0=18；QEMU异常入口使priv从0变1、scause=8；返回前a0=2；helper_sret使priv恢复0；用户PC回到ecall地址+4。

**COW扩展当前未完成，基础评分通过不能代替COW验证。** 若被问当前完成度，直接说明“基础任务完成，普通fork是立即复制，COW目前整理了设计但还没有实现”。

## 临场速记

- fork建孩子，exec换程序，exit先成僵尸，wait最后回收。
- kernel_execve负责内核启动用户程序；do_execve换映像；load_icode建ELF地址空间与现场。
- 先恢复寄存器、栈和返回地址，再执行sret；sret不替你切页表。
- parent/cptr管理亲属，PTE和引用计数管理共享物理页。
- COW是“先共享只读、写时拆分”，当前代码尚未实现。
- 当前返回链是forkrets和__trapret，没有exec_user_return这个函数。

## 当前代码定位

| 问题 | 文件/函数 |
|---|---|
| 用户API和ecall | user/libs/ulib.c、user/libs/syscall.c |
| 调用号与内核分发 | libs/unistd.h、kern/syscall/syscall.c |
| exec、fork、exit、wait、init | kern/process/proc.c |
| 保存恢复与sret | kern/trap/trapentry.S |
| 异常识别、epc推进、退出/调度检查 | kern/trap/trap.c |
| VMA复制 | kern/mm/vmm.c 的 dup_mmap |
| 当前立即复制页实现 | kern/mm/pmm.c 的 copy_range |
| 页表权限位 | kern/mm/mmu.h |
| 用户程序嵌入内核 | Makefile、KERNEL_EXECVE宏 |
