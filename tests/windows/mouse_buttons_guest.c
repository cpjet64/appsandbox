/* Exercise the production guest connection reader with fragmented packets.
 * Record SendInput at the OS boundary so this test cannot click the operator's desktop. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../tools/transport/asb_transport.h"
#include "../../src/core/protocol.h"

static void check(int ok, const char *message)
{
    if (!ok) { fprintf(stderr, "guest: %s\n", message); exit(1); }
}

struct AsbConn {
    const unsigned char *data;
    size_t size;
    int ready;
};

static int receive_bytes(AsbConn *c, void *buf, int length)
{
    size_t count = min(c->size, (size_t)min(length, 7));
    memcpy(buf, c->data, count);
    c->size -= count;
    c->data += count;
    return (int)count;
}

static int record_reply(AsbConn *c, const void *buf, int length)
{
    if (length == sizeof(UINT32) && *(const UINT32 *)buf == INPUT_READY_MAGIC) c->ready++;
    return length;
}

static INPUT injected[128];
static size_t inject_count;

static UINT WINAPI record_input(UINT n, INPUT *input, int size)
{
    check(n == 1 && size == sizeof(INPUT), "unexpected SendInput arguments");
    check(inject_count < ARRAYSIZE(injected), "too many injections");
    injected[inject_count++] = *input;
    return n;
}

#define SendInput record_input
#define OpenInputDesktop(a,b,c) NULL
#define fopen_s(file,path,mode) 1
#define asb_recv receive_bytes
#define asb_send record_reply
#define asb_set_timeout(client,rx,tx) ((void)0)
#define main guest_service_main
#include "../../tools/agent/appsandbox-input.c"
#undef main

void verify_guest(const InputPacket *packets, size_t count, const MOUSEINPUT *expected, size_t expected_count)
{
    AsbConn client = {(const unsigned char *)packets, count * sizeof(*packets), 0};
    inject_count = 0;
    handle_conn(&client);
    check(client.ready == 1 && client.size == 0, "guest handshake or packet framing");
    size_t actual = 0;
    for (size_t i = 0; i < inject_count; ++i) {
        check(injected[i].type == INPUT_MOUSE, "expected mouse input");
        MOUSEINPUT input = injected[i].mi;
        if (input.dwFlags & MOUSEEVENTF_MOVE) continue;
        check(actual < expected_count, "extra input");
        check(input.dwFlags == expected[actual].dwFlags, "incorrect Windows mouse flags");
        check(input.mouseData == expected[actual].mouseData, "incorrect XBUTTON selector or wheel delta");
        ++actual;
    }
    check(actual == expected_count, "missing input");
}
