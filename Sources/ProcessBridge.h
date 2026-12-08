#ifndef SILICA_PROCESS_BRIDGE_H
#define SILICA_PROCESS_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

typedef struct {
    int32_t pid;
    uint64_t startedMicros;
    char shortName[32];
    bool hasUsage;
    uint64_t cpuTicks;
    uint64_t energyNanojoules;
    uint64_t footprintBytes;
    uint64_t diskReadBytes;
    uint64_t diskWriteBytes;
} SilicaTaskRecord;

// Caller frees the array. A successful empty scan and an error both return count zero.
size_t SilicaCopyTasks(SilicaTaskRecord **records);
int32_t SilicaResponsiblePID(int32_t pid);
bool SilicaExecutablePath(int32_t pid, char *buffer, uint32_t size);

#endif
