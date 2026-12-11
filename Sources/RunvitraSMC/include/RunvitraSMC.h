// AppleSMC 的最小访问层：打开驱动、按键读写、按序号枚举键。
//
// SMC 没有公开文档；结构体布局与命令号与 smcFanControl、Stats 等开源工具使用的一致。
// 读取不需要 root；写入（调节风扇）只能由 root 运行的 runvitra-fan 执行。
#ifndef RUNVITRA_SMC_H
#define RUNVITRA_SMC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 打开 AppleSMC。成功返回 0，并写入连接句柄；没有 AppleSMC（如虚拟机）返回非 0。
int rv_smc_open(uint32_t *connection);
void rv_smc_close(uint32_t connection);

/// 读一个键。`key` 为 4 个字符。成功返回 0，`type` 为 4 字符类型加结尾 0，`bytes` 至少 32 字节。
int rv_smc_read(uint32_t connection, const char *key, char type[5], uint32_t *size, uint8_t bytes[32]);

/// 写一个键。字节数必须与键的大小一致。成功返回 0。
int rv_smc_write(uint32_t connection, const char *key, const uint8_t *bytes, uint32_t size);

/// Looks up a key's type and size (one call into AppleSMC). Callers cache the result
/// and then read with rv_smc_read_sized, which needs only one call per read.
int rv_smc_key_info(uint32_t connection, const char *key, char type[5], uint32_t *size);

/// Reads a key whose size is already known from rv_smc_key_info.
int rv_smc_read_sized(uint32_t connection, const char *key, uint32_t size, uint8_t bytes[32]);

/// 键的总数（`#KEY`）。
int rv_smc_key_count(uint32_t connection, uint32_t *count);

/// 第 `index` 个键的名字（4 个字符加结尾 0）。
int rv_smc_key_at(uint32_t connection, uint32_t index, char key[5]);

#ifdef __cplusplus
}
#endif

#endif
