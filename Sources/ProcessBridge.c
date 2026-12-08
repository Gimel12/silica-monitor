#include "ProcessBridge.h"
#include <libproc.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc.h>
#include <sys/sysctl.h>
#include <errno.h>

// This read-only libSystem entry point is optional. Executable-bundle grouping
// remains available on systems without process responsibility information.
extern pid_t responsibility_get_pid_responsible_for_pid(pid_t) __attribute__((weak_import));

static struct kinfo_proc *copyProcessList(size_t *count) {
    int selection[] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
    for (int attempt = 0; attempt < 4; attempt++) {
        size_t length = 0;
        if (sysctl(selection, 3, NULL, &length, NULL, 0) != 0 || !length) return NULL;
        length += 64 * sizeof(struct kinfo_proc);
        struct kinfo_proc *processes = malloc(length);
        if (!processes) return NULL;
        if (sysctl(selection, 3, processes, &length, NULL, 0) == 0) {
            *count = length / sizeof(*processes);
            return processes;
        }
        int error = errno;
        free(processes);
        if (error != ENOMEM) break;
    }
    return NULL;
}

size_t SilicaCopyTasks(SilicaTaskRecord **records) {
    *records = NULL;
    size_t count = 0;
    struct kinfo_proc *processes = copyProcessList(&count);
    if (!processes) return 0;
    SilicaTaskRecord *tasks = calloc(count, sizeof(*tasks));
    if (!tasks) {
        free(processes);
        return 0;
    }
    size_t used = 0;
    for (size_t i = 0; i < count; i++) {
        const struct extern_proc *process = &processes[i].kp_proc;
        if (process->p_pid <= 0 || process->p_stat == SZOMB) continue;
        SilicaTaskRecord *record = &tasks[used++];
        record->pid = process->p_pid;
        record->startedMicros = (uint64_t)process->p_starttime.tv_sec * 1000000 + process->p_starttime.tv_usec;
        memcpy(record->shortName, process->p_comm, sizeof(process->p_comm));
        struct rusage_info_v6 usage = {0};
        if (proc_pid_rusage(process->p_pid, RUSAGE_INFO_V6, (rusage_info_t *)&usage) == 0) {
            record->hasUsage = true;
            record->cpuTicks = usage.ri_user_time + usage.ri_system_time;
            record->energyNanojoules = usage.ri_energy_nj;
            record->footprintBytes = usage.ri_phys_footprint;
            record->diskReadBytes = usage.ri_diskio_bytesread;
            record->diskWriteBytes = usage.ri_diskio_byteswritten;
        }
    }
    free(processes);
    *records = tasks;
    return used;
}

int32_t SilicaResponsiblePID(int32_t pid) {
    return responsibility_get_pid_responsible_for_pid ? responsibility_get_pid_responsible_for_pid(pid) : -1;
}

bool SilicaExecutablePath(int32_t pid, char *buffer, uint32_t size) {
    return proc_pidpath(pid, buffer, size) > 0;
}
