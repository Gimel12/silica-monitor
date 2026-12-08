#include "SensorBridge.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <ctype.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

// IOReport's Energy Model publishes cumulative hardware energy in named units.
// Weak imports allow the other readings to continue if an OS release removes a symbol.
#define WEAK __attribute__((weak_import))
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t) WEAK;
extern CFTypeRef IOReportCreateSubscription(void *, CFDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef) WEAK;
extern CFDictionaryRef IOReportCreateSamples(CFTypeRef, CFMutableDictionaryRef, CFTypeRef) WEAK;
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef) WEAK;
extern CFStringRef IOReportChannelGetUnitLabel(CFDictionaryRef) WEAK;
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int32_t) WEAK;

// AppleSMC user-client selector 2 accepts this fixed-layout packet.
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t argument;
    uint8_t bytes[32];
} SMCRequest;
_Static_assert(sizeof(SMCRequest) == 80, "AppleSMC packet size mismatch");

enum EnergyKind { Other, CPU, GPU, ANE };

struct SilicaSensorReader {
    io_connect_t smc;
    io_service_t graphics;
    CFTypeRef subscription;
    CFMutableDictionaryRef channels;
    uint32_t cpuKeys[18], gpuKeys[8], powerKey;
    size_t cpuCount, gpuCount;
};

static enum EnergyKind energyKind(CFDictionaryRef channel) {
    CFStringRef name = IOReportChannelGetChannelName(channel);
    if (!name) return Other;
    if (CFEqual(name, CFSTR("CPU Energy"))) return CPU;
    if (CFEqual(name, CFSTR("GPU Energy"))) return GPU;
    if (CFEqual(name, CFSTR("ANE Energy"))) return ANE;
    char key[16];
    if (CFStringGetCString(name, key, sizeof(key), kCFStringEncodingASCII) &&
        strncmp(key, "ANE", 3) == 0 && isdigit((unsigned char)key[3])) {
        for (const char *p = key + 4; *p; ++p)
            if (!isdigit((unsigned char)*p)) return Other;
        return ANE;
    }
    return Other;
}

// macOS 27 may stop updating PMGR's legacy CPU and ANE accumulators. Use the model-specific
// aggregate counters when the running driver matches a documented mapping.
// Firmware mapping: https://github.com/vladkens/macmon/blob/main/src/clpc.rs
static void appendCLPCChannel(CFMutableArrayRef out, int64_t driver, int64_t id, CFStringRef name) {
    int64_t format = 1LL | (2LL << 16) | (1LL << 32);       // scalar, power category, one element
    int64_t nanojoules = (3LL << 56) | (118LL << 32);       // IOReport energy unit, 10^-9 J
    CFNumberRef driverNumber = CFNumberCreate(NULL, kCFNumberSInt64Type, &driver);
    CFNumberRef idNumber = CFNumberCreate(NULL, kCFNumberSInt64Type, &id);
    CFNumberRef formatNumber = CFNumberCreate(NULL, kCFNumberSInt64Type, &format);
    CFNumberRef unitNumber = CFNumberCreate(NULL, kCFNumberSInt64Type, &nanojoules);
    const void *values[] = {idNumber, formatNumber, name};
    CFArrayRef legend = CFArrayCreate(NULL, values, 3, &kCFTypeArrayCallBacks);
    const void *unitKeys[] = {CFSTR("IOReportChannelUnit")};
    const void *unitValues[] = {unitNumber};
    CFDictionaryRef info = CFDictionaryCreate(NULL, unitKeys, unitValues, 1,
                                               &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFMutableDictionaryRef descriptor = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                                                  &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(descriptor, CFSTR("DriverID"), driverNumber);
    CFDictionarySetValue(descriptor, CFSTR("DriverName"), CFSTR("AppleCLPC"));
    CFDictionarySetValue(descriptor, CFSTR("IOReportGroupName"), CFSTR("CLPC"));
    CFDictionarySetValue(descriptor, CFSTR("IOReportSubGroupName"), CFSTR("Energy Counters"));
    CFDictionarySetValue(descriptor, CFSTR("IOReportChannelInfo"), info);
    CFDictionarySetValue(descriptor, CFSTR("LegendChannel"), legend);
    CFArrayAppendValue(out, descriptor);
    CFRelease(descriptor);
    CFRelease(info);
    CFRelease(legend);
    CFRelease(unitNumber);
    CFRelease(formatNumber);
    CFRelease(idNumber);
    CFRelease(driverNumber);
}

typedef struct {
    const char *driver;
    uint32_t cpuKey, aneKey;
} CLPCKeys;

static const CLPCKeys clpcKeys[] = {
    {"com.apple.driver.AppleT6000CLPCv3", 0x47479059, 0x9aaa17f8},
    {"com.apple.driver.AppleT6002CLPC", 0xb501816b, 0x14d5a574},
    {"com.apple.driver.AppleT6020CLPC", 0xe301cd75, 0x7415fb0f},
    {"com.apple.driver.AppleT6022CLPC", 0x76f5fd21, 0x3c097307},
    {"com.apple.driver.AppleT6030CLPC", 0xbe03a01a, 0xb8990c38},
    {"com.apple.driver.AppleT6031CLPC", 0xd81e0084, 0x313a3be1},
    {"com.apple.driver.AppleT6032CLPC", 0xf4a21308, 0x63dc8e25},
    {"com.apple.driver.AppleT6041CLPC", 0x263cf1f0, 0x7849fb5c},
    {"com.apple.driver.AppleT6050CLPC", 0xd3ab60bb, 0x8c0f1c59},
    {"com.apple.driver.AppleT6050dCLPC", 0x18b3010e, 0x188bd883},
    {"com.apple.driver.AppleT8103CLPCv3", 0x2cdd31f2, 0x0667fb81},
    {"com.apple.driver.AppleT8112CLPC", 0xb5435137, 0xea089c36},
    {"com.apple.driver.AppleT8122CLPC", 0x54b51c99, 0x960afe2f},
    {"com.apple.driver.AppleT8132CLPC", 0x4a854d94, 0x1ff4a9ec},
    {"com.apple.driver.AppleT8140CLPC", 0x9bf54436, 0x569d941b},
    {"com.apple.driver.AppleT8142CLPC", 0x43708744, 0xbc5efdf0},
    {"com.apple.driver.AppleT8152CLPC", 0x485d4bfc, 0x9380c6bb},
};

static bool usesCLPC(CFMutableArrayRef selected) {
    char os[32] = {0};
    size_t length = sizeof(os);
    if (sysctlbyname("kern.osproductversion", os, &length, NULL, 0) != 0 || strncmp(os, "27.", 3) != 0)
        return false;
    io_service_t controller = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleCLPC"));
    if (controller) {
        CFTypeRef bundle = IORegistryEntryCreateCFProperty(controller, CFSTR("CFBundleIdentifier"), NULL, 0);
        uint64_t entryID = 0;
        char identifier[96];
        if (bundle && CFGetTypeID(bundle) == CFStringGetTypeID() &&
            CFStringGetCString(bundle, identifier, sizeof(identifier), kCFStringEncodingASCII) &&
            IORegistryEntryGetRegistryEntryID(controller, &entryID) == KERN_SUCCESS) {
            for (size_t i = 0; i < sizeof(clpcKeys) / sizeof(clpcKeys[0]); ++i) {
                if (strcmp(clpcKeys[i].driver, identifier) != 0) continue;
                appendCLPCChannel(selected, entryID, (16LL << 32) | clpcKeys[i].cpuKey, CFSTR("CPU Energy"));
                appendCLPCChannel(selected, entryID, (24LL << 32) | clpcKeys[i].aneKey, CFSTR("ANE Energy"));
                break;
            }
        }
        if (bundle) CFRelease(bundle);
        IOObjectRelease(controller);
    }
    // A missing CLPC mapping on 27 leaves these fields unavailable.
    return true;
}

static void openEnergy(SilicaSensorReader *r) {
    if (!IOReportCopyChannelsInGroup || !IOReportCreateSubscription ||
        !IOReportCreateSamples || !IOReportChannelGetChannelName ||
        !IOReportChannelGetUnitLabel || !IOReportSimpleGetIntegerValue) return;
    CFDictionaryRef group = IOReportCopyChannelsInGroup(CFSTR("Energy Model"), NULL, 0, 0, 0);
    if (!group) return;
    CFArrayRef all = CFDictionaryGetValue(group, CFSTR("IOReportChannels"));
    CFMutableDictionaryRef request = CFDictionaryCreateMutableCopy(NULL, 0, group);
    CFMutableArrayRef selected = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    if (all && request && selected) {
        bool clpc = usesCLPC(selected);
        bool aneTotal = false;
        for (CFIndex i = 0; i < CFArrayGetCount(all); ++i) {
            CFStringRef name = IOReportChannelGetChannelName(CFArrayGetValueAtIndex(all, i));
            if (name && CFEqual(name, CFSTR("ANE Energy"))) aneTotal = true;
        }
        for (CFIndex i = 0; i < CFArrayGetCount(all); ++i) {
            CFDictionaryRef channel = CFArrayGetValueAtIndex(all, i);
            enum EnergyKind kind = energyKind(channel);
            if (kind == Other || (clpc && kind != GPU)) continue;
            if (kind == ANE && aneTotal && !CFEqual(IOReportChannelGetChannelName(channel), CFSTR("ANE Energy"))) continue;
            CFArrayAppendValue(selected, channel);
        }
        if (CFArrayGetCount(selected)) {
            CFDictionarySetValue(request, CFSTR("IOReportChannels"), selected);
            r->subscription = IOReportCreateSubscription(NULL, request, &r->channels, 0, NULL);
        }
    }
    if (selected) CFRelease(selected);
    if (request) CFRelease(request);
    CFRelease(group);
}

static void readEnergy(SilicaSensorReader *r, SilicaSensorValues *v) {
    if (!r->subscription || !r->channels) return;
    CFDictionaryRef sample = IOReportCreateSamples(r->subscription, r->channels, NULL);
    if (!sample) return;
    CFArrayRef array = CFDictionaryGetValue(sample, CFSTR("IOReportChannels"));
    for (CFIndex i = 0; array && i < CFArrayGetCount(array); ++i) {
        CFDictionaryRef channel = CFArrayGetValueAtIndex(array, i);
        CFStringRef unit = IOReportChannelGetUnitLabel(channel);
        if (!unit) continue;
        double scale;
        if (CFEqual(unit, CFSTR("nJ"))) scale = 1e-9;
        else if (CFEqual(unit, CFSTR("uJ")) || CFEqual(unit, CFSTR("µJ"))) scale = 1e-6;
        else if (CFEqual(unit, CFSTR("mJ"))) scale = 1e-3;
        else if (CFEqual(unit, CFSTR("J"))) scale = 1;
        else continue;

        int64_t raw = IOReportSimpleGetIntegerValue(channel, 0);
        if (raw < 0) continue;
        double joules = raw * scale;
        switch (energyKind(channel)) {
            case CPU: v->cpuJoules = joules; break;
            case GPU: v->gpuJoules = joules; break;
            case ANE: v->aneJoules = (isnan(v->aneJoules) ? 0 : v->aneJoules) + joules; break;
            case Other: break;
        }
    }
    CFRelease(sample);
}

static bool smcCall(io_connect_t conn, const SMCRequest *request, SMCRequest *reply) {
    size_t size = sizeof(*reply);
    return conn && IOConnectCallStructMethod(conn, 2, request, sizeof(*request), reply, &size) == KERN_SUCCESS
        && size == sizeof(*reply) && reply->result == 0;
}

static uint32_t keyCode(const char *s) {
    return ((uint32_t)s[0] << 24) | ((uint32_t)s[1] << 16) | ((uint32_t)s[2] << 8) | (uint8_t)s[3];
}

static uint32_t availableFloatKey(io_connect_t conn, const char *name) {
    SMCRequest request = {.key = keyCode(name), .command = 9}, reply = {0};
    if (!smcCall(conn, &request, &reply) || reply.info.size != 4 || reply.info.type != keyCode("flt ")) return 0;
    return request.key;
}

static double readFloat(io_connect_t conn, uint32_t key) {
    SMCRequest request = {.key = key, .info = {.size = 4}, .command = 5}, reply = {0};
    if (!key || !smcCall(conn, &request, &reply)) return NAN;
    float value;
    memcpy(&value, reply.bytes, sizeof(value));
    return isfinite(value) ? value : NAN;
}

static double meanTemperature(io_connect_t conn, const uint32_t *keys, size_t count) {
    double sum = 0;
    size_t valid = 0;
    for (size_t i = 0; i < count; ++i) {
        double temperature = readFloat(conn, keys[i]);
        if (temperature > 0 && temperature < 130) { sum += temperature; ++valid; }
    }
    return valid ? sum / valid : NAN;
}

static void openSMC(SilicaSensorReader *r) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &r->smc);
    IOObjectRelease(service);
    if (result != KERN_SUCCESS) { r->smc = IO_OBJECT_NULL; return; }
    r->powerKey = availableFloatKey(r->smc, "PSTR");
    char chip[96] = {0};
    size_t length = sizeof(chip);
    if (sysctlbyname("machdep.cpu.brand_string", chip, &length, NULL, 0) != 0 ||
        strncmp(chip, "Apple M5", 8) != 0) return;

    // M5 die sensors. Query key metadata once because the available subset varies by SKU.
    const char *cpu[] = {"Tp00","Tp04","Tp08","Tp0C","Tp0G","Tp0K","Tp0O","Tp0R","Tp0U",
                         "Tp0X","Tp0a","Tp0d","Tp0g","Tp0j","Tp0m","Tp0p","Tp0u","Tp0y"};
    const char *gpu[] = {"Tg0U","Tg0X","Tg0d","Tg0g","Tg0j","Tg1Y","Tg1c","Tg1g"};
    for (size_t i = 0; i < sizeof(cpu)/sizeof(cpu[0]); ++i) {
        uint32_t k = availableFloatKey(r->smc, cpu[i]);
        if (k) r->cpuKeys[r->cpuCount++] = k;
    }
    for (size_t i = 0; i < sizeof(gpu)/sizeof(gpu[0]); ++i) {
        uint32_t k = availableFloatKey(r->smc, gpu[i]);
        if (k) r->gpuKeys[r->gpuCount++] = k;
    }
}

static double gpuUtilization(io_service_t graphics) {
    if (!graphics) return NAN;
    CFTypeRef stats = IORegistryEntryCreateCFProperty(graphics, CFSTR("PerformanceStatistics"), NULL, 0);
    double value = NAN;
    if (stats && CFGetTypeID(stats) == CFDictionaryGetTypeID()) {
        CFTypeRef entry = CFDictionaryGetValue(stats, CFSTR("Device Utilization %"));
        if (entry && CFGetTypeID(entry) == CFNumberGetTypeID())
            CFNumberGetValue(entry, kCFNumberDoubleType, &value);
    }
    if (stats) CFRelease(stats);
    return value >= 0 && value <= 100 ? value : NAN;
}

SilicaSensorReader *SilicaOpenSensors(void) {
    SilicaSensorReader *r = calloc(1, sizeof(*r));
    if (r) {
        r->graphics = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"));
        openSMC(r);
        openEnergy(r);
    }
    return r;
}

SilicaSensorValues SilicaReadSensors(SilicaSensorReader *r) {
    SilicaSensorValues v = {NAN, NAN, NAN, NAN, NAN, NAN, NAN};
    if (r) {
        readEnergy(r, &v);
        v.gpuPercent = gpuUtilization(r->graphics);
        v.cpuCelsius = meanTemperature(r->smc, r->cpuKeys, r->cpuCount);
        v.gpuCelsius = meanTemperature(r->smc, r->gpuKeys, r->gpuCount);
        double power = readFloat(r->smc, r->powerKey);
        if (power > 0) v.systemWatts = power;
    }
    return v;
}

void SilicaCloseSensors(SilicaSensorReader *r) {
    if (!r) return;
    if (r->subscription) CFRelease(r->subscription);
    if (r->channels) CFRelease(r->channels);
    if (r->graphics) IOObjectRelease(r->graphics);
    if (r->smc) IOServiceClose(r->smc);
    free(r);
}
