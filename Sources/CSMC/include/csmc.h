#ifndef CSMC_H
#define CSMC_H
#include <stdint.h>

/// Opens the AppleSMC service. Returns 0 on success.
int smc_open(void);
void smc_close(void);

/// Reads a 4-char key and decodes it to a double (flt, ui8/16/32, sp78, fpe2).
/// Returns 0 on success.
int smc_read_double(const char *key, double *out);

/// Enumerates every SMC key whose name starts with `prefix_char`
/// (e.g. 'T') and whose value decodes to a plausible temperature.
/// Writes 5-byte NUL-terminated names into `out`. Returns the count.
int smc_list_temp_keys(char (*out)[5], int max);

/// Same as smc_list_temp_keys, but comma-joined into `buf` (e.g. "Tp01,Tp05").
/// Returns the number of keys.
int smc_temp_keys_joined(char *buf, int size);

/// Number of fans reported by the SMC (0 on fanless Macs).
int smc_fan_count(void);
#endif
