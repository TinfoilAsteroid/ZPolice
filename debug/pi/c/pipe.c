/* A transport over stdin / stdout, for the tests on a PC (tests/test_piaccel.py drives nexsim's Pi debug slave on
 * the other end).  Each exchange: "X <hex of the bytes sent>" on stdout, then a line of the hex of the bytes that
 * came back on stdin. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "piaccel.h"

static int hexval(int c)
{
    return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
}

static int pipe_exchange(Transport *t, const uint8_t *tx, uint8_t *rx, size_t n)
{
    (void)t;
    fputs("X ", stdout);
    for (size_t k = 0; k < n; k++)
        printf("%02x", tx[k]);
    putchar('\n');
    fflush(stdout);
    for (size_t k = 0; k < n; k++) {
        int a = getchar(), b = getchar();
        if (hexval(a) < 0 || hexval(b) < 0)
            return -1;
        rx[k] = (uint8_t)(hexval(a) << 4 | hexval(b));
    }
    int c;
    while ((c = getchar()) != '\n')
        if (c == EOF)
            return -1;
    return 0;
}

static void pipe_close(Transport *t)
{
    (void)t;
}

Transport *pipe_open(void)
{
    static Transport t = {pipe_exchange, 0, pipe_close, NULL};
    return &t;
}
