#ifndef M4_SHM_SERIAL_H
#define M4_SHM_SERIAL_H

#include <stdint.h>
#include <stddef.h>

/*
 * Lock-free Shared-Memory Serial Ring Buffer between Cortex-M4 and Linux A9.
 * Located at 0x84700000 (inside the 8 MB reserved M4 DDR 0x84000000-0x847FFFFF).
 * Works identically on Linux 4.1.15 and mainline Linux 6.12 LTS (no MCC driver needed).
 */

#define M4_SHM_SERIAL_BASE  0x84700000u
#define M4_SHM_SERIAL_MAGIC 0x4D345348u /* "M4SH" */
#define M4_SHM_RING_SIZE    4096u       /* Must be power of 2 */
#define M4_SHM_RING_MASK    (M4_SHM_RING_SIZE - 1u)

typedef struct {
    volatile uint32_t magic;
    volatile uint32_t version;
    /* M4 -> A9 (TX from M4 perspective) */
    volatile uint32_t tx_head;
    volatile uint32_t tx_tail;
    /* A9 -> M4 (RX from M4 perspective) */
    volatile uint32_t rx_head;
    volatile uint32_t rx_tail;
    uint32_t reserved[10];
    volatile uint8_t tx_buf[M4_SHM_RING_SIZE];
    volatile uint8_t rx_buf[M4_SHM_RING_SIZE];
} m4_shm_serial_t;

#define M4_SHM_SERIAL ((m4_shm_serial_t *)M4_SHM_SERIAL_BASE)

static inline void m4_shm_dmb(void) {
#if defined(__arm__) || defined(__thumb__)
    __asm__ volatile ("dmb" ::: "memory");
#else
    __sync_synchronize();
#endif
}

static inline void m4_shm_serial_init(void) {
    m4_shm_serial_t *s = M4_SHM_SERIAL;
    if (s->magic != M4_SHM_SERIAL_MAGIC) {
        s->tx_head = 0u;
        s->tx_tail = 0u;
        s->rx_head = 0u;
        s->rx_tail = 0u;
        s->version = 1u;
        m4_shm_dmb();
        s->magic = M4_SHM_SERIAL_MAGIC;
        m4_shm_dmb();
    }
}

static inline int32_t m4_shm_serial_putc(uint8_t c) {
    m4_shm_serial_t *s = M4_SHM_SERIAL;
    uint32_t head = s->tx_head;
    uint32_t next = (head + 1u) & M4_SHM_RING_MASK;
    if (next == s->tx_tail) {
        return 0; /* Ring full: drop instead of stalling M4 */
    }
    s->tx_buf[head] = c;
    m4_shm_dmb();
    s->tx_head = next;
    return 1;
}

static inline int32_t m4_shm_serial_write(const uint8_t *buf, uint32_t len) {
    int32_t written = 0;
    for (uint32_t i = 0u; i < len; i++) {
        if (!m4_shm_serial_putc(buf[i])) {
            break;
        }
        written++;
    }
    return written;
}

static inline void m4_shm_serial_puts(const char *str) {
    while (*str) {
        m4_shm_serial_putc((uint8_t)(*str++));
    }
}

static inline uint32_t m4_shm_serial_available(void) {
    m4_shm_serial_t *s = M4_SHM_SERIAL;
    return (s->rx_head - s->rx_tail) & M4_SHM_RING_MASK;
}

static inline int m4_shm_serial_getc(void) {
    m4_shm_serial_t *s = M4_SHM_SERIAL;
    uint32_t tail = s->rx_tail;
    if (tail == s->rx_head) {
        return -1;
    }
    uint8_t c = s->rx_buf[tail];
    m4_shm_dmb();
    s->rx_tail = (tail + 1u) & M4_SHM_RING_MASK;
    return (int)c;
}

#endif /* M4_SHM_SERIAL_H */
