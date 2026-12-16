#include "csmc.h"
#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <string.h>
#include <stdio.h>

typedef struct { uint8_t major, minor, build, reserved; uint16_t release; } Vers;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } PLimit;
typedef struct { uint32_t dataSize, dataType; uint8_t attr; } KeyInfo;
typedef struct {
    uint32_t key; Vers vers; PLimit pl; KeyInfo ki;
    uint8_t result, status, data8; uint32_t data32; uint8_t bytes[32];
} Param;

enum { CMD_READ = 5, CMD_INDEX = 8, CMD_INFO = 9 };

static io_connect_t conn = 0;

static uint32_t fourcc(const char *s) {
    return ((uint32_t)(uint8_t)s[0] << 24) | ((uint32_t)(uint8_t)s[1] << 16) |
           ((uint32_t)(uint8_t)s[2] << 8) | (uint32_t)(uint8_t)s[3];
}
static void unfourcc(uint32_t v, char *o) {
    o[0] = v >> 24; o[1] = v >> 16; o[2] = v >> 8; o[3] = v; o[4] = 0;
}

static int call(Param *in, Param *out) {
    size_t n = sizeof(Param);
    return IOConnectCallStructMethod(conn, 2, in, sizeof(Param), out, &n);
}

static int read_raw(uint32_t key, KeyInfo *ki, uint8_t *buf) {
    Param i = {0}, o = {0};
    i.key = key; i.data8 = CMD_INFO;
    if (call(&i, &o) || o.result) return -1;
    *ki = o.ki;
    Param r = {0}, ro = {0};
    r.key = key; r.ki.dataSize = ki->dataSize; r.data8 = CMD_READ;
    if (call(&r, &ro) || ro.result) return -1;
    memcpy(buf, ro.bytes, 32);
    return 0;
}

static int decode(const KeyInfo *ki, const uint8_t *b, double *v) {
    char t[5]; unfourcc(ki->dataType, t);
    if (!strcmp(t, "flt ") && ki->dataSize == 4) { float f; memcpy(&f, b, 4); *v = f; return 0; }
    if (!strcmp(t, "ui8 "))  { *v = b[0]; return 0; }
    if (!strcmp(t, "ui16"))  { *v = (b[0] << 8) | b[1]; return 0; }
    if (!strcmp(t, "ui32"))  { *v = ((uint32_t)b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3]; return 0; }
    if (!strcmp(t, "sp78"))  { *v = (int16_t)((b[0] << 8) | b[1]) / 256.0; return 0; }
    if (!strcmp(t, "fpe2"))  { *v = ((b[0] << 8) | b[1]) / 4.0; return 0; }
    return -1;
}

int smc_open(void) {
    if (conn) return 0;
    io_service_t s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSMC"));
    if (!s) return -1;
    kern_return_t kr = IOServiceOpen(s, mach_task_self(), 0, &conn);
    IOObjectRelease(s);
    if (kr != KERN_SUCCESS) { conn = 0; return -1; }
    return 0;
}

void smc_close(void) {
    if (conn) { IOServiceClose(conn); conn = 0; }
}

int smc_read_double(const char *key, double *out) {
    if (!conn || strlen(key) != 4) return -1;
    KeyInfo ki; uint8_t b[32];
    if (read_raw(fourcc(key), &ki, b)) return -1;
    return decode(&ki, b, out);
}

int smc_list_temp_keys(char (*out)[5], int max) {
    if (!conn) return 0;
    double total = 0;
    if (smc_read_double("#KEY", &total)) return 0;
    int count = 0;
    for (uint32_t i = 0; i < (uint32_t)total && count < max; i++) {
        Param in = {0}, o = {0};
        in.data8 = CMD_INDEX; in.data32 = i;
        if (call(&in, &o) || o.result) continue;
        char name[5]; unfourcc(o.key, name);
        if (name[0] != 'T') continue;
        double v;
        if (smc_read_double(name, &v) || v <= 0 || v >= 130) continue;
        memcpy(out[count++], name, 5);
    }
    return count;
}

int smc_temp_keys_joined(char *buf, int size) {
    static char names[512][5];
    int n = smc_list_temp_keys(names, 512);
    int pos = 0;
    for (int i = 0; i < n; i++) {
        if (pos + 6 >= size) break;
        if (i) buf[pos++] = ',';
        memcpy(buf + pos, names[i], 4); pos += 4;
    }
    buf[pos] = 0;
    return n;
}

int smc_fan_count(void) {
    double v;
    if (smc_read_double("FNum", &v)) return 0;
    return (int)v;
}
