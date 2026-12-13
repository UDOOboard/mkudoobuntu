/*
 * m4-serial-bridge.c - Userspace Linux PTY bridge for UDOO Neo Cortex-M4
 *
 * Bridges the lock-free shared-memory ring buffer at 0x84700000 to a standard
 * Linux PTY symlinked at /dev/ttyMCC (compatible with Arduino Serial Monitor,
 * picocom, pyserial, CNCjs, etc. on mainline Linux 6.x without MCC drivers).
 *
 * Build: gcc -O2 -Wall -Wextra m4-serial-bridge.c -o /usr/local/bin/m4-serial-bridge -lutil
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <poll.h>
#include <pty.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>

#define M4_SHM_SERIAL_BASE  0x84700000u
#define M4_SHM_SERIAL_MAGIC 0x4D345348u
#define M4_SHM_RING_SIZE    4096u
#define M4_SHM_RING_MASK    (M4_SHM_RING_SIZE - 1u)
#define M4_SHM_MAP_SIZE     16384u

typedef struct {
    volatile uint32_t magic;
    volatile uint32_t version;
    volatile uint32_t tx_head;
    volatile uint32_t tx_tail;
    volatile uint32_t rx_head;
    volatile uint32_t rx_tail;
    uint32_t reserved[10];
    volatile uint8_t tx_buf[M4_SHM_RING_SIZE];
    volatile uint8_t rx_buf[M4_SHM_RING_SIZE];
} m4_shm_serial_t;

static volatile sig_atomic_t running = 1;

static void on_signal(int sig) {
    (void)sig;
    running = 0;
}

static inline void shm_mb(void) {
    __sync_synchronize();
}

int main(int argc, char **argv) {
    const char *link_path = (argc > 1) ? argv[1] : "/dev/ttyMCC";

    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);

    int mem_fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (mem_fd < 0) {
        perror("open(/dev/mem)");
        return 1;
    }

    void *map = mmap(NULL, M4_SHM_MAP_SIZE, PROT_READ | PROT_WRITE,
                     MAP_SHARED, mem_fd, M4_SHM_SERIAL_BASE);
    if (map == MAP_FAILED) {
        perror("mmap(0x84700000)");
        close(mem_fd);
        return 1;
    }

    m4_shm_serial_t *shm = (m4_shm_serial_t *)map;
    if (shm->magic != M4_SHM_SERIAL_MAGIC) {
        shm->tx_head = 0;
        shm->tx_tail = 0;
        shm->rx_head = 0;
        shm->rx_tail = 0;
        shm->version = 1;
        shm_mb();
        shm->magic = M4_SHM_SERIAL_MAGIC;
        shm_mb();
    }

    int master_fd = -1, slave_fd = -1;
    char slave_name[128] = {0};
    if (openpty(&master_fd, &slave_fd, slave_name, NULL, NULL) < 0) {
        perror("openpty");
        munmap(map, M4_SHM_MAP_SIZE);
        close(mem_fd);
        return 1;
    }

    struct termios tio;
    if (tcgetattr(slave_fd, &tio) == 0) {
        cfmakeraw(&tio);
        tcsetattr(slave_fd, TCSANOW, &tio);
    }

    /* Non-blocking master so bridge never stalls when no client is attached */
    int flags = fcntl(master_fd, F_GETFL, 0);
    fcntl(master_fd, F_SETFL, flags | O_NONBLOCK);

    /* Grant dialout group read/write access on PTY */
    struct group *gr = getgrnam("dialout");
    if (gr) {
        if (chown(slave_name, 0, gr->gr_gid) != 0) {
            perror("chown");
        }
    }
    chmod(slave_name, 0660);

    unlink(link_path);
    if (symlink(slave_name, link_path) < 0) {
        perror("symlink");
    }

    fprintf(stderr, "m4-serial-bridge: %s -> %s (SHM 0x%08x)\n",
            link_path, slave_name, M4_SHM_SERIAL_BASE);

    uint8_t buf[512];
    while (running) {
        /* 1. Drain M4 -> A9 (tx_buf) to PTY master */
        uint32_t n = 0;
        uint32_t tail = shm->tx_tail;
        uint32_t head = shm->tx_head;
        shm_mb();
        while (tail != head && n < sizeof(buf)) {
            buf[n++] = shm->tx_buf[tail];
            tail = (tail + 1u) & M4_SHM_RING_MASK;
        }
        if (n > 0) {
            shm_mb();
            shm->tx_tail = tail;
            ssize_t w = write(master_fd, buf, n);
            (void)w;
        }

        /* 2. Poll PTY master for A9 -> M4 (rx_buf) */
        struct pollfd pfd = { .fd = master_fd, .events = POLLIN };
        int pr = poll(&pfd, 1, 2); /* 2 ms tick */
        if (pr > 0 && (pfd.revents & POLLIN)) {
            ssize_t r = read(master_fd, buf, sizeof(buf));
            if (r > 0) {
                uint32_t rhead = shm->rx_head;
                for (ssize_t i = 0; i < r; i++) {
                    uint32_t next = (rhead + 1u) & M4_SHM_RING_MASK;
                    if (next == shm->rx_tail) break;
                    shm->rx_buf[rhead] = buf[i];
                    rhead = next;
                }
                shm_mb();
                shm->rx_head = rhead;
            }
        }
    }

    unlink(link_path);
    close(master_fd);
    close(slave_fd);
    munmap(map, M4_SHM_MAP_SIZE);
    close(mem_fd);
    return 0;
}
