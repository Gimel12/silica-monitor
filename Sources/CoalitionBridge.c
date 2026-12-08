#include "CoalitionBridge.h"
#include <libproc.h>
#include <stddef.h>
#include <string.h>

#if defined(__arm64__)
// XNU's append-only coalition_resource_usage layout, read through gpu_energy_nj.
// These word offsets are documented in osfmk/mach/coalition.h.
// https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/coalition.h
enum {
    TASKS_STARTED = 0, TASKS_EXITED = 1, CPU_ENERGY_NJ = 11,
    QOS_COUNT = 23, ANE_ENERGY_NJ = 39, GPU_ENERGY_NJ = 41
};
extern int coalition_info_resource_usage(uint64_t coalition, void *usage, size_t size)
    __attribute__((weak_import));
#endif

uint64_t SilicaResourceCoalition(int32_t pid) {
#if defined(__arm64__)
    // PROC_PIDCOALITIONINFO (20) returns resource and jetsam IDs, then three reserved words.
    uint64_t response[5] = {0};
    if (pid > 0 && proc_pidinfo(pid, 20, 0, response, sizeof(response)) == sizeof(response)) {
        return response[0];
    }
#else
    (void)pid;
#endif
    return 0;
}

bool SilicaCoalitionEnergy(uint64_t group, SilicaCoalitionCounters *result) {
#if defined(__arm64__)
    if (!group || !result || !coalition_info_resource_usage) return false;
    // Kernels with shorter records leave the new tail fields untouched.
    uint64_t fields[GPU_ENERGY_NJ + 1];
    memset(fields, 0xff, sizeof(fields));
    if (coalition_info_resource_usage(group, fields, sizeof(fields)) != 0 ||
        fields[GPU_ENERGY_NJ] == UINT64_MAX || fields[ANE_ENERGY_NJ] == UINT64_MAX ||
        fields[CPU_ENERGY_NJ] == UINT64_MAX || fields[QOS_COUNT] != 7 ||
        fields[TASKS_EXITED] > fields[TASKS_STARTED]) return false;
    *result = (SilicaCoalitionCounters){
        .started = fields[TASKS_STARTED], .exited = fields[TASKS_EXITED],
        .cpuNanojoules = fields[CPU_ENERGY_NJ], .gpuNanojoules = fields[GPU_ENERGY_NJ],
        .aneNanojoules = fields[ANE_ENERGY_NJ]
    };
    return true;
#else
    (void)group;
    (void)result;
    return false;
#endif
}
