#ifndef SILICA_COALITION_BRIDGE_H
#define SILICA_COALITION_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint64_t started, exited;
    uint64_t cpuNanojoules, gpuNanojoules, aneNanojoules;
} SilicaCoalitionCounters;

uint64_t SilicaResourceCoalition(int32_t pid);
bool SilicaCoalitionEnergy(uint64_t group, SilicaCoalitionCounters *result);

#endif
