#include "RunvitraSMC.h"

#ifdef __APPLE__
#include <IOKit/IOKitLib.h>
#include <string.h>

enum {
    kSMCKernelIndex = 2,
    kSMCReadBytes = 5,
    kSMCWriteBytes = 6,
    kSMCReadIndex = 8,
    kSMCReadKeyInfo = 9,
};

typedef struct {
    char major;
    char minor;
    char build;
    char reserved[1];
    UInt16 release;
} SMCVersion;

typedef struct {
    UInt16 version;
    UInt16 length;
    UInt32 cpuPLimit;
    UInt32 gpuPLimit;
    UInt32 memPLimit;
} SMCPLimitData;

typedef struct {
    UInt32 dataSize;
    UInt32 dataType;
    char dataAttributes;
} SMCKeyInfo;

typedef struct {
    UInt32 key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfo keyInfo;
    char result;
    char status;
    char data8;
    UInt32 data32;
    unsigned char bytes[32];
} SMCKeyData;

_Static_assert(sizeof(SMCKeyData) == 80, "SMCKeyData 必须是 80 字节");

static UInt32 fourcc(const char *k) {
    return ((UInt32)(unsigned char)k[0] << 24) | ((UInt32)(unsigned char)k[1] << 16) |
           ((UInt32)(unsigned char)k[2] << 8) | (UInt32)(unsigned char)k[3];
}

static void unfourcc(UInt32 v, char out[5]) {
    out[0] = (char)(v >> 24);
    out[1] = (char)(v >> 16);
    out[2] = (char)(v >> 8);
    out[3] = (char)v;
    out[4] = 0;
}

static kern_return_t call(io_connect_t c, SMCKeyData *in, SMCKeyData *out) {
    size_t outSize = sizeof(SMCKeyData);
    return IOConnectCallStructMethod(c, kSMCKernelIndex, in, sizeof(SMCKeyData), out, &outSize);
}

static int key_info(io_connect_t c, const char *key, SMCKeyInfo *info) {
    SMCKeyData in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = fourcc(key);
    in.data8 = kSMCReadKeyInfo;
    kern_return_t r = call(c, &in, &out);
    if (r != KERN_SUCCESS) return (int)r;
    if (out.result != 0) return 0x100 | (unsigned char)out.result;
    *info = out.keyInfo;
    return 0;
}

int rv_smc_open(uint32_t *connection) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return -1;
    io_connect_t conn = 0;
    kern_return_t r = IOServiceOpen(service, mach_task_self(), 0, &conn);
    IOObjectRelease(service);
    if (r != KERN_SUCCESS) return (int)r;
    *connection = conn;
    return 0;
}

void rv_smc_close(uint32_t connection) {
    if (connection) IOServiceClose(connection);
}

int rv_smc_read(uint32_t connection, const char *key, char type[5], uint32_t *size, uint8_t bytes[32]) {
    SMCKeyInfo info;
    int r = key_info(connection, key, &info);
    if (r != 0) return r;
    if (info.dataSize > 32) return -2;
    SMCKeyData in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = fourcc(key);
    in.keyInfo.dataSize = info.dataSize;
    in.data8 = kSMCReadBytes;
    kern_return_t kr = call(connection, &in, &out);
    if (kr != KERN_SUCCESS) return (int)kr;
    if (out.result != 0) return 0x100 | (unsigned char)out.result;
    unfourcc(info.dataType, type);
    *size = info.dataSize;
    memcpy(bytes, out.bytes, 32);
    return 0;
}

int rv_smc_key_info(uint32_t connection, const char *key, char type[5], uint32_t *size) {
    SMCKeyInfo info;
    int r = key_info(connection, key, &info);
    if (r != 0) return r;
    unfourcc(info.dataType, type);
    *size = info.dataSize;
    return 0;
}

int rv_smc_read_sized(uint32_t connection, const char *key, uint32_t size, uint8_t bytes[32]) {
    if (size > 32) return -2;
    SMCKeyData in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = fourcc(key);
    in.keyInfo.dataSize = size;
    in.data8 = kSMCReadBytes;
    kern_return_t kr = call(connection, &in, &out);
    if (kr != KERN_SUCCESS) return (int)kr;
    if (out.result != 0) return 0x100 | (unsigned char)out.result;
    memcpy(bytes, out.bytes, 32);
    return 0;
}

int rv_smc_write(uint32_t connection, const char *key, const uint8_t *bytes, uint32_t size) {
    SMCKeyInfo info;
    int r = key_info(connection, key, &info);
    if (r != 0) return r;
    if (info.dataSize != size || size > 32) return -3;
    SMCKeyData in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = fourcc(key);
    in.data8 = kSMCWriteBytes;
    in.keyInfo.dataSize = size;
    memcpy(in.bytes, bytes, size);
    kern_return_t kr = call(connection, &in, &out);
    if (kr != KERN_SUCCESS) return (int)kr;
    if (out.result != 0) return 0x100 | (unsigned char)out.result;
    return 0;
}

int rv_smc_key_count(uint32_t connection, uint32_t *count) {
    char type[5];
    uint32_t size = 0;
    uint8_t bytes[32];
    int r = rv_smc_read(connection, "#KEY", type, &size, bytes);
    if (r != 0) return r;
    if (size < 4) return -4;
    *count = ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | bytes[3];
    return 0;
}

int rv_smc_key_at(uint32_t connection, uint32_t index, char key[5]) {
    SMCKeyData in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.data8 = kSMCReadIndex;
    in.data32 = index;
    kern_return_t r = call(connection, &in, &out);
    if (r != KERN_SUCCESS) return (int)r;
    if (out.result != 0) return 0x100 | (unsigned char)out.result;
    unfourcc(out.key, key);
    return 0;
}

#else

int rv_smc_open(uint32_t *connection) { (void)connection; return -1; }
void rv_smc_close(uint32_t connection) { (void)connection; }
int rv_smc_read(uint32_t c, const char *k, char t[5], uint32_t *s, uint8_t b[32]) { (void)c; (void)k; (void)t; (void)s; (void)b; return -1; }
int rv_smc_write(uint32_t c, const char *k, const uint8_t *b, uint32_t s) { (void)c; (void)k; (void)b; (void)s; return -1; }
int rv_smc_key_info(uint32_t c, const char *k, char t[5], uint32_t *s) { (void)c; (void)k; (void)t; (void)s; return -1; }
int rv_smc_read_sized(uint32_t c, const char *k, uint32_t s, uint8_t b[32]) { (void)c; (void)k; (void)s; (void)b; return -1; }
int rv_smc_key_count(uint32_t c, uint32_t *n) { (void)c; (void)n; return -1; }
int rv_smc_key_at(uint32_t c, uint32_t i, char k[5]) { (void)c; (void)i; (void)k; return -1; }

#endif
