#ifndef SILICA_SENSOR_BRIDGE_H
#define SILICA_SENSOR_BRIDGE_H

typedef struct SilicaSensorReader SilicaSensorReader;

typedef struct {
    double cpuJoules, gpuJoules, aneJoules;
    double cpuCelsius, gpuCelsius, gpuPercent, systemWatts;
} SilicaSensorValues;

SilicaSensorReader *SilicaOpenSensors(void);
SilicaSensorValues SilicaReadSensors(SilicaSensorReader *reader);
void SilicaCloseSensors(SilicaSensorReader *reader);

#endif
