#include <stdio.h>
#include <ulib.h>

int zero;

int
main(void) {
    // C division by zero is undefined and GCC may remove it. Execute the
    // actual RISC-V instruction to demonstrate its specified quotient (-1).
    int quotient;
    asm volatile("divw %0, %1, %2" : "=r"(quotient) : "r"(1), "r"(zero));
    cprintf("value is %d.\n", quotient);
    panic("FAIL: T.T\n");
}

