/*
 * shm_serial_override.cpp - Drop-in replacement for UDOO Neo's legacy MCC v2 Serial backend.
 *
 * Place in hardware/UDOO/solox/cores/arduino/ alongside m4_shm_serial.h.
 * Because UDOO's platform.txt links with `-z muldefs` and compiles core sources
 * ahead of udooneo.a, these definitions override the legacy mqx_uartclass_*_mcc
 * functions so Arduino `Serial` works over the lock-free shared-memory ring buffer
 * at 0x84700000 (paired with Linux m4-serial-bridge -> /dev/ttyMCC on Linux 6.x).
 */
#include <stdint.h>
#include "UARTClass.h"
#include "UART_mqx_mcc.h"
#include "m4_shm_serial.h"

static void shm_drain_rx_to_serial(void) {
    int c;
    while ((c = m4_shm_serial_getc()) >= 0) {
        Serial.IrqHandler((uint8_t)c);
    }
}

extern "C" {

int mqx_uartclass_init_mcc(void) {
    m4_shm_serial_init();
    return 0;
}

void mqx_uartclass_end_mcc(void) {
    /* Keep ring buffer intact across Serial.end() */
}

void mqx_uartclass_flush_mcc(void) {
    shm_drain_rx_to_serial();
}

int32_t mqx_uartclass_write_mcc(const uint8_t uc_data) {
    shm_drain_rx_to_serial();
    return m4_shm_serial_putc(uc_data);
}

int32_t mqx_uartclass_write_buffer_mcc(const uint8_t *ptr, uint16_t len) {
    shm_drain_rx_to_serial();
    return m4_shm_serial_write(ptr, len);
}

/* Arduino yield() is called inside delay() and between loop() iterations */
void yield(void) {
    shm_drain_rx_to_serial();
}

} /* extern "C" */
