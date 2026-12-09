/*
 pipeline hazard test for the Xqmac instructions in cvw (44 checks; 36 with -DNO_QREQ, for a core without qreq)
 */
#include "runtime.h"

#define ONES 0x0101010101010101ULL
#define QMAC(rd, rs1, rs2) ".insn r 0x0b, 0, 0, " rd ", " rs1 ", " rs2 "\n"
#define QREQ(rd, rs1, rs2) ".insn r 0x0b, 1, 0, " rd ", " rs1 ", " rs2 "\n"

static uint64_t failed, checks;
static void check(const char *what, uint64_t got, uint64_t want)
{
    checks++;
    if (got != want)
    {
        failed++;
        rt_puts("FAILED: ");
        rt_report(what, got);
    }
}

int main(void)
{
    static volatile uint64_t mem[2] = {1000, 0};
    uint64_t r, t, one = ONES;

    for (int rep = 0; rep < 4; rep++)
    {
        /* load immediately before qmac8 that accumulates into the loaded register */
        __asm__ volatile("ld %0, 0(%1)\n" QMAC("%0", "%2", "%2") : "=&r"(r) : "r"(mem), "r"(one) : "memory");
        check("load then qmac rd", r, 1008);

        /* load immediately before qmac8 that reads the loaded value as rs1: bytes of 1000 are -24 and 3 */
        __asm__ volatile("li %0, 5\n ld %1, 0(%2)\n" QMAC("%0", "%1", "%3")
                         : "=&r"(r), "=&r"(t) : "r"(mem), "r"(one) : "memory");
        check("load then qmac rs1", r, (uint64_t)(int64_t)(5 - 24 + 3));

        /* mul result used as the accumulator by the next instruction */
        __asm__ volatile("li %0, 7\n mul %0, %0, %0\n" QMAC("%0", "%1", "%1") : "=&r"(r) : "r"(one));
        check("mul then qmac rd", r, 57);

        /* four back-to-back accumulations into the same register */
        __asm__ volatile("li %0, 0\n" QMAC("%0", "%1", "%1") QMAC("%0", "%1", "%1")
                             QMAC("%0", "%1", "%1") QMAC("%0", "%1", "%1") : "=&r"(r) : "r"(one));
        check("qmac x4 same rd", r, 32);

        /* producer two instructions earlier */
        __asm__ volatile("li %0, 100\n nop\n" QMAC("%0", "%1", "%1") : "=&r"(r) : "r"(one));
        check("li, nop, qmac", r, 108);

        /* result used immediately by add, branch and store */
        __asm__ volatile("li %0, 0\n" QMAC("%0", "%1", "%1") "addi %0, %0, 1\n" : "=&r"(r) : "r"(one));
        check("qmac then addi", r, 9);
        __asm__ volatile("li %0, 0\n li %1, 8\n" QMAC("%0", "%2", "%2") "beq %0, %1, 1f\n li %0, -1\n 1:\n"
                         : "=&r"(r), "=&r"(t) : "r"(one));
        check("qmac then branch", r, 8);
        __asm__ volatile("li %0, 0\n" QMAC("%0", "%1", "%1") "sd %0, 8(%2)\n" : "=&r"(r) : "r"(one), "r"(mem)
                         : "memory");
        check("qmac then store", mem[1], 8);

        /* qmac8 flushed */
        __asm__ volatile("li %0, 500\n beq x0, x0, 1f\n" QMAC("%0", "%1", "%1") "1:\n" : "=&r"(r) : "r"(one));
        check("flushed qmac", r, 500);

#ifndef NO_QREQ                    /* -DNO_QREQ: for the core that has qmac8 only (36 checks instead of 44) */
        /* qreq fed by a load (mem[0] = 1000, multiplier 0.5 gives 500, clamped to 127), result used at once */
        __asm__ volatile("ld %1, 0(%2)\n" QREQ("%0", "%1", "%3") "addi %0, %0, 1\n"
                         : "=&r"(r), "=&r"(t) : "r"(mem), "r"((uint64_t)(1u << 30)) : "memory");
        check("load, qreq, addi", r, 128);

        /* qreq result as the accumulator of a qmac8 immediately after it */
        __asm__ volatile("li %1, 100\n" QREQ("%0", "%1", "%3") QMAC("%0", "%2", "%2")
                         : "=&r"(r), "=&r"(t) : "r"(one), "r"((uint64_t)(1u << 30)));
        check("qreq then qmac rd", r, 58);
#endif
    }

    rt_report("CHECKS", checks);
    rt_report("FAILED", failed);
    rt_puts(failed ? "FAIL\n" : "PASS\n");
    return failed != 0;
}
