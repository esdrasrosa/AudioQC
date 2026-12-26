// Ponte mínima entre o AudioQC (Swift) e o miniaudio: lista dispositivos e grava áudio em float.
#ifndef AQC_CAPTURE_H
#define AQC_CAPTURE_H

#ifdef __cplusplus
extern "C" {
#endif

/// kind: 0 = som do sistema (loopback de uma saída), 1 = entrada (placa, mesa, microfone)
typedef struct aqc_device_info {
    char name[256];
    int kind;
    int index;
    int isDefault;
} aqc_device_info;

/// Chamado na thread de áudio com amostras intercaladas (L R L R…).
typedef void (*aqc_audio_cb)(void *user, const float *interleaved, unsigned int frames, unsigned int channels);

typedef struct aqc_capture aqc_capture;

/// 1 se este sistema grava o som do sistema (loopback WASAPI, só no Windows).
int aqc_loopback_supported(void);

/// Preenche até `max` dispositivos; devolve quantos achou (ou -1 em erro).
int aqc_list_devices(aqc_device_info *out, int max);

/// Abre a gravação. index < 0 = dispositivo padrão. Devolve NULL em erro (mensagem em err).
aqc_capture *aqc_open(int kind, int index, aqc_audio_cb cb, void *user,
                      unsigned int *outSampleRate, unsigned int *outChannels, char *err, int errLen);

void aqc_close(aqc_capture *c);

#ifdef __cplusplus
}
#endif
#endif
