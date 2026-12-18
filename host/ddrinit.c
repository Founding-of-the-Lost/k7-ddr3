/* ddrinit: host-side DDR3 bring-up for the K7 Base C memtest image (no soft CPU on the FPGA).
 *
 * Runs LiteX's own liblitedram (sdram.c, accessors.c, unmodified) on the PC. Every CSR access is
 * forwarded over the UARTBone serial bridge (COMx, 115200 8N1). Then the gateware BIST
 * (generator + checker) tests the whole 1 GiB.
 *
 * usage: ddrinit.exe COMn [test_mib=1024]   (COMn = the board's CH340 UART port)
 * Read-only toward the PC: it only talks to the serial port. Nothing here touches PCIe.
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

#include <generated/csr.h>
#include <generated/sdram_phy.h>
#include <liblitedram/sdram.h>
#include <liblitedram/accessors.h>

static HANDLE port = INVALID_HANDLE_VALUE;
static unsigned long n_reads, n_writes;
static LARGE_INTEGER qpf;

static void die(const char *m) { fprintf(stderr, "FATAL: %s (err %lu)\n", m, GetLastError()); exit(2); }

static void ser_write(const uint8_t *b, DWORD n) {
    DWORD w;
    if (!WriteFile(port, b, n, &w, NULL) || w != n) die("serial write");
}
static void ser_read(uint8_t *b, DWORD n) {
    DWORD got = 0;
    while (got < n) {
        DWORD r;
        if (!ReadFile(port, b + got, n - got, &r, NULL)) die("serial read");
        if (r == 0) { fprintf(stderr, "FATAL: UARTBone read timeout (%lu of %lu bytes)\n", got, n); exit(3); }
        got += r;
    }
}

/* UARTBone: [cmd, len, addr/4 (BE32), data (BE32)...]. 0x01 = write burst, 0x02 = read burst. */
void csr_write_simple(unsigned long v, unsigned long a) {
    uint32_t w = (uint32_t)(a >> 2);
    uint8_t p[10] = {0x01, 1, w >> 24, w >> 16, w >> 8, w,
                     (uint8_t)(v >> 24), (uint8_t)(v >> 16), (uint8_t)(v >> 8), (uint8_t)v};
    ser_write(p, 10);
    n_writes++;
}
unsigned long csr_read_simple(unsigned long a) {
    uint32_t w = (uint32_t)(a >> 2);
    uint8_t p[6] = {0x02, 1, w >> 24, w >> 16, w >> 8, w}, r[4];
    ser_write(p, 6);
    ser_read(r, 4);
    n_reads++;
    return ((uint32_t)r[0] << 24) | ((uint32_t)r[1] << 16) | ((uint32_t)r[2] << 8) | r[3];
}

/* The FPGA BIOS's cdelay(i) spins i NOPs at sys_clk (80 MHz, several cycles each). Here: i x 100 ns,
 * which is longer than the CPU version, so every JEDEC wait is still met. */
void cdelay(int i) {
    if (i <= 0) return;
    LARGE_INTEGER t0, t;
    QueryPerformanceCounter(&t0);
    LONGLONG ticks = (LONGLONG)i * qpf.QuadPart / 10000000;
    do QueryPerformanceCounter(&t); while (t.QuadPart - t0.QuadPart < ticks);
}

/* sdram.c's sdram_init() calls these after leveling; this tool uses the gateware BIST instead. */
int memtest(unsigned int *addr, unsigned long maxsize) { (void)addr; (void)maxsize; return 1; }
void memspeed(unsigned int *addr, unsigned long size, bool read_only, bool random) { (void)addr; (void)size; (void)read_only; (void)random; }

static double now_s(void) { LARGE_INTEGER t; QueryPerformanceCounter(&t); return (double)t.QuadPart / qpf.QuadPart; }

static void open_port(const char *name) {
    char path[64];
    snprintf(path, sizeof path, "\\\\.\\%s", name);
    port = CreateFileA(path, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (port == INVALID_HANDLE_VALUE) die("open serial port");
    DCB d = {0};
    d.DCBlength = sizeof d;
    if (!GetCommState(port, &d)) die("GetCommState");
    d.BaudRate = 115200; d.ByteSize = 8; d.Parity = NOPARITY; d.StopBits = ONESTOPBIT;
    d.fBinary = 1; d.fOutxCtsFlow = 0; d.fOutxDsrFlow = 0; d.fDtrControl = DTR_CONTROL_ENABLE;
    d.fRtsControl = RTS_CONTROL_ENABLE; d.fOutX = 0; d.fInX = 0;
    if (!SetCommState(port, &d)) die("SetCommState");
    COMMTIMEOUTS to = {0};
    to.ReadIntervalTimeout = 50; to.ReadTotalTimeoutConstant = 500; to.ReadTotalTimeoutMultiplier = 10;
    to.WriteTotalTimeoutConstant = 1000;
    SetCommTimeouts(port, &to);
    PurgeComm(port, PURGE_RXCLEAR | PURGE_TXCLEAR);
}

/* One generator (write) + checker (read) pass over [base, base+len). Returns errors. */
static uint32_t bist(uint32_t base, uint32_t len, double *wr_mibs, double *rd_mibs) {
    sdram_generator_reset_write(1);
    sdram_generator_random_write(1);
    sdram_generator_base_write(base);
    sdram_generator_end_write(base + len);
    sdram_generator_length_write(len);
    sdram_generator_start_write(1);
    while (sdram_generator_done_read() == 0) Sleep(1);
    uint32_t wt = sdram_generator_ticks_read();

    sdram_checker_reset_write(1);
    sdram_checker_random_write(1);
    sdram_checker_base_write(base);
    sdram_checker_end_write(base + len);
    sdram_checker_length_write(len);
    sdram_checker_start_write(1);
    while (sdram_checker_done_read() == 0) Sleep(1);
    uint32_t rt = sdram_checker_ticks_read();
    uint32_t err = sdram_checker_errors_read();
    double f = CONFIG_CLOCK_FREQUENCY;
    *wr_mibs = wt ? len / (wt / f) / 1048576.0 : 0;
    *rd_mibs = rt ? len / (rt / f) / 1048576.0 : 0;
    return err;
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    QueryPerformanceFrequency(&qpf);
    if (argc < 2) { fprintf(stderr, "usage: %s COMn [test_mib=1024] [bist|negctl|fast]\n", argv[0]); return 1; }
    double w = 0, r = 0;
    unsigned test_mib = argc > 2 ? (unsigned)atoi(argv[2]) : 1024;
    if (test_mib < 1 || test_mib > 1024) test_mib = 1024;
    open_port(argv[1]);
    double t0 = now_s();

    /* 1. Link check: identifier string and the scratch register. */
    char ident[64] = {0};
    for (int i = 0; i < 63; i++) {
        ident[i] = (char)csr_read_simple(CSR_IDENTIFIER_MEM_BASE + 4 * i);
        if (!ident[i]) break;
    }
    printf("ident: \"%s\"\n", ident);
    if (strncmp(ident, "K7 Base C LiteDRAM", 18) != 0) { printf("RESULT: FAIL (wrong or no image)\n"); return 4; }
#ifdef CSR_SCN2CTL_BASE
    scn2ctl_ready_write(0);   /* v38: SCN2 stays locked out until this run's BIST has passed */
    printf("scn2ctl: status %02x (bit0 PLL locked, bit1 ready) -> ready cleared\n", (unsigned)scn2ctl_status_read());
#endif
    ctrl_scratch_write(0x12345678);
    uint32_t s1 = ctrl_scratch_read();
    ctrl_scratch_write(0xA5A55A5A);
    uint32_t s2 = ctrl_scratch_read();
    printf("scratch: %08x %08x %s\n", s1, s2, (s1 == 0x12345678 && s2 == 0xA5A55A5A) ? "OK" : "BAD");
    if (s1 != 0x12345678 || s2 != 0xA5A55A5A) { printf("RESULT: FAIL (CSR bus)\n"); return 4; }

    /* "bist" as 3rd argument: the FPGA still holds the earlier calibration; skip init/leveling. */
    int bist_only = argc > 3 && (strcmp(argv[3], "bist") == 0 || strcmp(argv[3], "negctl") == 0);
    int fast_mode = argc > 3 && strcmp(argv[3], "fast") == 0;
    if (bist_only) {
        if (sdram_dfii_control_read() != 0x01) { printf("RESULT: FAIL (DRAM not under hardware control; run full init first)\n"); return 4; }
        printf("bist-only: reusing existing calibration\n");
        goto run_bist;
    }

    /* 2. Same steps as liblitedram sdram_init(), minus its CPU-side memtest. */
    printf("sys_clk %.1f MHz, tCK taps (half_sys8x*4): %lu\n", CONFIG_CLOCK_FREQUENCY / 1e6,
           (unsigned long)ddrphy_half_sys8x_taps_read() * 4);
    /* As sdram_init(): clear the "forced value" tables (C zero-init would force delay 0 / bitslip 0). */
    sdram_write_leveling_rst_cmd_delay(0);
    for (int i = 0; i < 16; i++) sdram_write_leveling_rst_dat_delay(i, 0);
    for (int i = 0; i < 16; i++) sdram_write_leveling_rst_bitslip(i, 0);
    ddrphy_rdphase_write(SDRAM_PHY_RDPHASE);
    ddrphy_wrphase_write(SDRAM_PHY_WRPHASE);
    sdram_software_control_on();
    ddrphy_rst_write(1);
    cdelay(1000);
    ddrphy_rst_write(0);
    cdelay(1000);
    init_sequence();
    printf("init sequence done (%.1f s)\n", now_s() - t0);
    if (fast_mode) {
        /* Replay the M1 hardware calibration (results/hw-20261208-run4, 1 GiB BIST clean) instead of scanning:
         * cmd/clk 0; write leveling DQS+DQ 10/10/13/11; write latency bitslip 0; DQ-DQS centred 9/8/11/10;
         * read bitslip 1, read delay 23/23/21/21. BIST below decides; on errors we fall back to full leveling. */
        static const int wl[4] = {10, 10, 13, 11}, wdq[4] = {9, 8, 11, 10}, rd[4] = {23, 23, 21, 21}, rbs = 1;
        sdram_rst_clock_delay();
        for (int m = 0; m < SDRAM_PHY_MODULES; m++) {
            sdram_leveling_action(m, 0, write_rst_delay);
            for (int i = 0; i < wl[m]; i++) sdram_leveling_action(m, 0, write_inc_delay);
            sdram_leveling_action(m, 0, write_rst_dq_bitslip);
            sdram_leveling_action(m, 0, write_rst_dq_delay);
            for (int i = 0; i < wdq[m]; i++) sdram_leveling_action(m, 0, write_inc_dq_delay);
            sdram_leveling_action(m, 0, read_rst_dq_bitslip);
            for (int i = 0; i < rbs; i++) sdram_leveling_action(m, 0, read_inc_dq_bitslip);
            sdram_leveling_action(m, 0, read_rst_dq_delay);
            for (int i = 0; i < rd[m]; i++) sdram_leveling_action(m, 0, read_inc_dq_delay);
        }
        sdram_software_control_off();
        printf("fast calibration loaded (%.1f s, %lu CSR writes)\n", now_s() - t0, n_writes);
        uint32_t e = bist(0, 16u << 20, &w, &r);
        printf("fast check BIST 16 MiB: errors %u\n", e);
        if (e) {
            printf("fast calibration rejected -> full leveling\n");
            fast_mode = 0;
            sdram_software_control_on();
            ddrphy_rst_write(1); cdelay(1000); ddrphy_rst_write(0); cdelay(1000);
            init_sequence();
        }
    }
    if (!fast_mode) {
        sdram_leveling();
        sdram_software_control_off();
        printf("leveling done (%.1f s, %lu CSR reads, %lu writes)\n", now_s() - t0, n_reads, n_writes);
    }

run_bist:;
    /* 3. Gateware BIST: small, then growing regions, then the requested size. */
    /* Negative control: write random data, check expecting the counter pattern. Must report errors. */
    if (argc > 3 && strcmp(argv[3], "negctl") == 0) {
        uint32_t len = 1u << 20;
        sdram_generator_reset_write(1); sdram_generator_random_write(1);
        sdram_generator_base_write(0); sdram_generator_end_write(len); sdram_generator_length_write(len);
        sdram_generator_start_write(1); while (sdram_generator_done_read() == 0) Sleep(1);
        sdram_checker_reset_write(1); sdram_checker_random_write(0);
        sdram_checker_base_write(0); sdram_checker_end_write(len); sdram_checker_length_write(len);
        sdram_checker_start_write(1); while (sdram_checker_done_read() == 0) Sleep(1);
        uint32_t ne = sdram_checker_errors_read();
        printf("NEGATIVE CONTROL (pattern mismatch, 1 MiB): checker errors %u -> %s\n", ne, ne ? "checker works" : "CHECKER BROKEN");
        uint32_t e2 = bist(0, len, &w, &r);
        printf("re-check with matching pattern: errors %u\n", e2);
        return ne && !e2 ? 0 : 5;
    }
    uint32_t sizes[] = {64u << 10, 1u << 20, 16u << 20, 256u << 20};
    uint64_t total_err = 0;
    for (unsigned k = 0; k < sizeof sizes / sizeof sizes[0]; k++) {
        if (sizes[k] > (test_mib << 20)) break;
        uint32_t e = bist(0, sizes[k], &w, &r);
        printf("BIST %6u KiB @0: errors %u  (write %.0f MiB/s, read %.0f MiB/s)\n", sizes[k] >> 10, e, w, r);
        total_err += e;
    }
    /* Full requested size in 64 MiB chunks, chunk base varies so every address bit is exercised. */
    uint32_t chunk = 64u << 20;
    uint64_t end = (uint64_t)test_mib << 20;
    for (uint64_t b = 0; b < end; b += chunk) {
        uint32_t len = (uint32_t)((end - b) < chunk ? (end - b) : chunk);
        uint32_t e = bist((uint32_t)b, len, &w, &r);
        printf("BIST %4llu-%4llu MiB: errors %u  (write %.0f MiB/s, read %.0f MiB/s)\n",
               (unsigned long long)(b >> 20), (unsigned long long)((b + len) >> 20), e, w, r);
        total_err += e;
    }
    /* Whole range in one pass: a stuck/shorted upper address line would alias and show up here.
     * The BIST base/end/length registers are exactly 30 bits for 1 GiB, so 0x40000000 would wrap to 0
     * (and the engine never finishes). The engine also masks burst addresses with (length-1), so lengths
     * must be multiples of 32 MiB to avoid self-aliasing. Two 992 MiB passes (at 0 and at +32 MiB) cover all
     * of 1 GiB, each crossing the top address bit, with the pattern shifted between them. */
    uint32_t e = 0;
    if (end == (1ull << 30)) {
        uint32_t big = (uint32_t)(end - (32u << 20));
        e = bist(0, big, &w, &r);
        printf("BIST single pass 0-992 MiB: errors %u  (write %.0f MiB/s, read %.0f MiB/s)\n", e, w, r);
        total_err += e;
        e = bist(32u << 20, big, &w, &r);
        printf("BIST single pass 32-1024 MiB: errors %u  (write %.0f MiB/s, read %.0f MiB/s)\n", e, w, r);
    }
    total_err += e;
#ifdef CSR_SCN2CTL_BASE
    /* v38: SCN2 may use the DRAM only after a clean BIST in this session (and under hardware control) */
    scn2ctl_ready_write(total_err == 0 && sdram_dfii_control_read() == 0x01 ? 1 : 0);
    printf("scn2ctl: ready=%u status %02x\n", (unsigned)scn2ctl_ready_read(), (unsigned)scn2ctl_status_read());
#endif
    printf("RESULT: %s  (total checker errors %llu, %.1f s)\n", total_err ? "FAIL" : "PASS",
           (unsigned long long)total_err, now_s() - t0);
    CloseHandle(port);
    return total_err ? 5 : 0;
}
