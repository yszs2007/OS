# Lab5 三终端 GDB 答辩调试手册（简短演示版）

按老师通知：**现场简单演示、讲解关键部分；详细单步、完整调用栈、TCG分析和排错记录放报告。** 本手册把环境准备放在前面，现场从B部分开始。

| 终端 | 固定用途 |
|---|---|
| 终端1 | 运行带调试符号的QEMU，运行期间不输入其他命令 |
| 终端2 | sudo gdb，调试宿主机QEMU源码 |
| 终端3 | RISC-V GDB，调试QEMU里面的ucore和用户程序 |

## 使用规则

- ▶️：命令可照输。🔴：先从指定输出取值，替换尖括号占位符后再输入，**不要保留尖括号**。
- 每条命令标题标明唯一输入终端；代码框之外的说明不输入。
- GDB命令必须等到该终端出现 `(gdb)` 后输入；显示 `Continuing` 时不要继续粘贴。
- 终端2暂停QEMU期间，终端3暂时不响应属于正常情况，应先完成终端2的观察并continue。
- `tbreak` 和 `thbreak` 都是一次性断点，命中后自动删除，减少现场清理断点的操作。
- PID、ecall地址、sret地址、源码行号随本次输出填写；18、异常原因8、priv的0/1是机制中的值，不是待替换的示例。

## A．提前准备：答辩前完成，现场不重新编译、不重新找地址

### A1．终端1启动QEMU

三个窗口都使用WSL Ubuntu。若某窗口还是PowerShell，先在那个窗口输入 `wsl -d Ubuntu`，进入Ubuntu后再按下面的终端编号操作。

**▶️ 输入｜终端1・WSL｜命令01**

```bash
cd "/mnt/c/Users/Chunjie Hao/Desktop/操作系统实验/lab5/lab5新"
```

进入代码目录。下面的编译和启动在这里执行。

**▶️ 输入｜终端1・WSL｜命令02**

```bash
make clean
```

清除旧的编译文件。仅在尚未启动QEMU时执行。

**▶️ 输入｜终端1・WSL｜命令03**

```bash
make
```

编译当前内核和用户程序。编译失败就停止准备。

**▶️ 输入｜终端1・WSL｜命令04**

```bash
make debug QEMU="$HOME/oslab-qemu-debug/qemu-8.2.2+ds/build-lab2/qemu-system-riscv64 -L /usr/share/qemu"
```

指定已有的带符号QEMU并暂停启动。目录名含lab2只表示该模拟器以前在那里编译，启动后保持终端1不动。

### A2．终端2附加QEMU

**▶️ 输入｜终端2・WSL｜命令05**

```bash
pgrep -af qemu-system-riscv64
```

找出实际执行QEMU、参数含 `-kernel bin/ucore.img -s -S` 的那一行。记录行首PID，不选 `make debug` 那一行。

**▶️ 输入｜终端2・WSL｜命令06**

```bash
sudo gdb
```

启动调试QEMU的GDB。要求密码时输入Ubuntu密码，输入过程不显示字符。

**▶️ 输入｜终端2・GDB｜命令07**

```gdb
set pagination off
```

关闭输出分页。后续不会因翻页提示误操作。

**🔴 先填写再输入｜终端2・GDB｜命令08**

```gdb
attach <QEMU进程号>
```

取终端2刚才pgrep输出中实际QEMU那一行的首个整数，替换占位符。每次重启QEMU都要重新查询PID。

**▶️ 输入｜终端2・GDB｜命令09**

```gdb
handle SIGPIPE nostop noprint
```

避免SIGPIPE信号打断调试。这项设置沿用Lab2指导书。

**▶️ 输入｜终端2・GDB｜命令10**

```gdb
continue
```

恢复QEMU。看到Continuing后切换终端3，不再操作终端2。

### A3．终端3连接并加载用户程序符号

**▶️ 输入｜终端3・WSL｜命令11**

```bash
cd "/mnt/c/Users/Chunjie Hao/Desktop/操作系统实验/lab5/lab5新"
```

进入相同代码目录。让GDB找到内核和用户符号文件。

**▶️ 输入｜终端3・WSL｜命令12**

```bash
make gdb
```

连接ucore的远程调试接口。必须看到Remote debugging；连接超时则先排查，不能接着设置断点。

**▶️ 输入｜终端3・GDB｜命令13**

```gdb
set remotetimeout unlimited
```

按老师要求取消远程响应的等待超时。尤其在终端2暂停QEMU时，终端3需要耐心等待；它不能修复已经退出的QEMU。

**▶️ 输入｜终端3・GDB｜命令14**

```gdb
set pagination off
```

关闭输出分页。后面可以完整查看汇编。

**▶️ 输入｜终端3・GDB｜命令15**

```gdb
add-symbol-file obj/__user_hello.out
```

加载hello用户程序符号。若询问确认，输入y，等到重新出现GDB提示符。

**▶️ 输入｜终端3・GDB｜命令16**

```gdb
thbreak user/libs/syscall.c:sys_getpid
```

设置一次性硬件断点，选择getpid作为演示对象。必须看到断点设置成功后才能继续。

**▶️ 输入｜终端3・GDB｜命令17**

```gdb
continue
```

运行到用户函数sys_getpid。确认命中断点而不是程序已退出。

**▶️ 输入｜终端3・GDB｜命令18**

```gdb
disassemble sys_getpid
```

找出右侧指令为ecall的行。记下这行左侧以0x开头的完整地址，不取尖括号里的偏移。

**🔴 先填写再输入｜终端3・GDB｜命令19**

```gdb
set $ecall_pc = <ecall指令地址>
```

用上一条汇编输出里ecall那一行的实际地址替换占位符。本手册不提供固定示例地址。

**▶️ 输入｜终端3・GDB｜命令20**

```gdb
set $return_pc = $ecall_pc + 4
```

计算系统调用的用户返回地址。ecall固定长4字节，不需要人工猜地址。

**▶️ 输入｜终端3・GDB｜命令21**

```gdb
thbreak *$ecall_pc
```

在ecall处设置一次性硬件断点。暂停时该指令还没有执行。

**▶️ 输入｜终端3・GDB｜命令22**

```gdb
continue
```

运行到ecall之前。后面准备过程中不要再continue。

**▶️ 输入｜终端3・GDB｜命令23**

```gdb
shell riscv64-unknown-elf-objdump -d --disassemble=__trapret bin/kernel
```

读取本地内核文件的汇编，找出右侧为sret的行。取行首冒号前的十六进制地址；此处不读取用户态目标的内核虚拟内存，避免访问权限报错。

**🔴 先填写再输入｜终端3・GDB｜命令24**

```gdb
set $sret_pc = <sret指令地址>
```

取上一条输出里sret那一行冒号前的完整十六进制地址，在前面加0x后替换占位符；若已有0x则不要重复添加。该变量在终端3设置，不要去终端2输入。

**▶️ 输入｜终端3・GDB｜命令25**

```gdb
thbreak __alltraps
```

设置一次性异常入口断点。执行ecall之后在内核入口明确停住。

**▶️ 输入｜终端3・GDB｜命令26**

```gdb
thbreak *$sret_pc
```

设置一次性sret断点。后面可以直接运行到返回指令，不逐条恢复几十个寄存器。

**▶️ 输入｜终端3・GDB｜命令27**

```gdb
thbreak *$return_pc
```

设置一次性用户返回断点。用来确认系统调用确实返回到用户程序。

### A4．终端2记录源码行号并设置ecall断点

⌨️ **终端2按一次Ctrl+C**：暂停QEMU，等到出现 `(gdb)`。不要在终端1按Ctrl+C。

**▶️ 输入｜终端2・GDB｜命令28**

```gdb
list helper_sret
```

查看QEMU的sret实现。开始寻找这个函数末尾的return retpc语句。

**▶️ 输入｜终端2・GDB｜命令29**

```gdb
list
```

继续向后显示源码，可重复本条。记录helper_sret函数内、riscv_cpu_set_mode之后的return retpc语句左侧行号，不要取后一个helper_mret函数的行号。

📝 **把刚才找到的十进制行号写在这里：________。** 现场B4的until命令使用它，届时不重新翻源码。

**▶️ 输入｜终端2・GDB｜命令30**

```gdb
tbreak riscv_cpu_do_interrupt if cs->exception_index == 8
```

设置一次性条件断点，捕获用户ecall。命中一次会自动删除。

**▶️ 输入｜终端2・GDB｜命令31**

```gdb
continue
```

放行QEMU，等待终端3执行ecall。终端2应显示Continuing，终端3仍停在ecall之前。

### 准备完成后的状态

- 终端1：QEMU运行中，不动。
- 终端2：显示Continuing，等待捕获ecall。
- 终端3：停在用户ecall之前，有GDB提示符。
- 已记录helper_sret末尾返回语句行号，三个关键指令断点已准备好。

**这时停止准备，等助教来看再从B部分开始。不要提前执行下面的si，否则会消耗一次性断点。**

## B．现场简短演示：只展示进入内核、返回用户态

### B1．终端3：用户请求getpid


**▶️ 输入｜终端3・GDB｜命令32**

```gdb
x/i $pc
```

展示当前指令。必须为ecall，若不是就先核查当前位置。

**▶️ 输入｜终端3・GDB｜命令33**

```gdb
info registers a0
```

展示系统调用号，预期为18（0x12）。讲：“用户程序通过ecall请求getpid服务。”

**▶️ 输入｜终端3・GDB｜命令34**

```gdb
si
```

执行ecall。随后立即看终端2，终端3暂时等待是正常的。

### B2．终端2：QEMU模拟U模式进入S模式

确认终端2命中riscv_cpu_do_interrupt，再输入：

**▶️ 输入｜终端2・GDB｜命令35**

```gdb
set $env = &((RISCVCPU *)cs)->env
```

取出QEMU模拟的RISC-V CPU状态。此时该函数参数cs才有效。

**▶️ 输入｜终端2・GDB｜命令36**

```gdb
p $env->priv
```

展示切换前特权级。预期为0，表示U模式。

**▶️ 输入｜终端2・GDB｜命令37**

```gdb
finish
```

执行完当前异常入口模拟函数。直接到函数返回，不在现场逐行展开源码。

**▶️ 输入｜终端2・GDB｜命令38**

```gdb
p $env->priv
```

展示切换后特权级。预期为1，表示S模式。

**▶️ 输入｜终端2・GDB｜命令39**

```gdb
p/x $env->scause
```

展示异常原因为8。讲：“QEMU把用户ecall处理为进入S模式的异常。”

📸 **报告截图点①：保存priv的0→1变化及scause=8。现场无需为了截图重复演示。**

**▶️ 输入｜终端2・GDB｜命令40**

```gdb
tbreak helper_sret if (env->mstatus & 0x100) == 0
```

设置下一次返回U模式时的QEMU断点。只捕获一次，命中后自动删除。

**▶️ 输入｜终端2・GDB｜命令41**

```gdb
continue
```

恢复QEMU。终端3应停在之前准备的一次性__alltraps断点。

### B3．终端3：直接运行到sret

**▶️ 输入｜终端3・GDB｜命令42**

```gdb
continue
```

从__alltraps直接运行到准备好的sret断点。必须确认此次停在sret，而非其他异常位置。

**▶️ 输入｜终端3・GDB｜命令43**

```gdb
x/i $pc
```

展示返回指令sret。这里不需要逐条演示RESTORE_ALL的寄存器恢复。

**▶️ 输入｜终端3・GDB｜命令44**

```gdb
info registers sepc a0
```

展示用户返回地址和返回值。讲：“内核已处理getpid，a0是PID，sret将回到ecall的下一条指令。”

**▶️ 输入｜终端3・GDB｜命令45**

```gdb
si
```

执行sret。切到终端2观察QEMU处理过程，不在终端3重复单步。

### B4．终端2：QEMU模拟S模式返回U模式

确认终端2命中helper_sret，再输入：

**▶️ 输入｜终端2・GDB｜命令46**

```gdb
p env->priv
```

展示返回前模式。预期为1，表示S模式。

**🔴 先填写再输入｜终端2・GDB｜命令47**

```gdb
until <返回语句行号>
```

用A4记录的helper_sret末尾return retpc语句行号替换占位符。运行到模式已恢复、函数尚未返回的位置；这里不用finish跨入TCG动态代码。

**▶️ 输入｜终端2・GDB｜命令48**

```gdb
p env->priv
```

展示恢复后的模式。预期为0，讲：“sret的模拟处理已经把CPU恢复到U模式。”

📸 **报告截图点②：保存helper_sret以及priv的1→0变化。**

**▶️ 输入｜终端2・GDB｜命令49**

```gdb
continue
```

恢复QEMU。终端3会在准备好的用户返回地址停住。

### B5．终端3：确认系统调用返回

**▶️ 输入｜终端3・GDB｜命令50**

```gdb
info registers pc a0
```

确认PC为ecall地址加4，a0为当前hello进程PID（默认启动为2）。讲：“已经返回用户程序，getpid调用完成。”

📸 **报告截图点③：保存用户返回PC及a0返回值。**

**现场演示到这里结束，保持当前状态即可，不必再继续敲收尾命令。**

## C．三句必须会讲的话

1. “终端3调试模拟器里的ucore，终端2调试QEMU自身；它们观察的是客户机与宿主模拟器两个层次。”
2. “ecall触发用户环境调用，QEMU模拟保存异常地址和原因、切换特权级，再进入ucore异常入口；内核按调用号分发并把结果写回a0。”
3. “内核软件先恢复寄存器和返回现场，sret再完成架构规定的模式及状态恢复；QEMU通过TCG翻译和helper等路径模拟这些指令。”

报告中补充：完整调用栈、QEMU关键源码解释、寄存器变化证据、TCG翻译路径、异常排查及AI协作记录。基础程序运行与grade证据另放实验报告，不混进这段GDB现场演示。

## D．只在出错时使用

### D1．出现No registers、The program is not being run、断点不支持


**▶️ 输入｜终端3・GDB｜命令51**

```gdb
info inferiors
```

若Description为null且Connection为空，当前已经没有活动目标。先停止演示，不能继续输入断点或continue。

另开临时终端4（WSL），只用于排查，不参与三终端演示。

**▶️ 输入｜临时终端4・WSL｜命令52**

```bash
pgrep -af qemu-system-riscv64
```

无输出表示QEMU已经退出：退出终端2、3旧GDB，从A1重新启动，重新查询PID。若仍有QEMU，先把四个窗口的最新状态交给AI判断。

### D2．出现Ignoring packet error或长时间等待

先看终端2是否停在QEMU断点上。若是，按当前B2或B4的步骤操作终端2，再continue；这时不要急着重连终端3，也不要在终端1按Ctrl+C。`set remotetimeout unlimited`在A3已经设置。

若提示符消失但终端2也没有命中预期断点，把两个GDB的最新输出交给AI核查。没有确认运行状态前，不要连续粘贴命令。

### D3．停在意外位置


**▶️ 输入｜终端3・GDB｜命令53**

```gdb
info breakpoints
```

仅当意外暂停发生在ucore调试窗口时执行。查看剩余断点，与当前指令输出一起交给AI。

**▶️ 输入｜终端2・GDB｜命令54**

```gdb
info breakpoints
```

仅当意外暂停发生在QEMU调试窗口时执行。两个GDB的断点互相独立，不要混用编号。

### D4．现场AI求助格式

“我正在按手册的A/B第几节操作，这是终端几的输出。请先判断是否在预期位置，只告诉我下一步在哪个终端输入什么。”

## E．依据与边界

三终端编号和启动顺序沿用Lab2《分支任务》的双重GDB架构；Lab5《分支任务：gdb调试系统调用以及返回》要求观察ecall和sret的模拟过程。老师新通知允许现场简单展示关键部分、更多细节放报告，本手册据此减少现场单步。

getpid作为演示对象、一次性断点和提前记录行号是针对当前项目整理的操作安排，不是指导书逐字命令。QEMU函数入口、特权级变化和getpid返回链已在本机实测；现场仍以本次输出为准。

