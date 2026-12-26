// Implementação da ponte com o miniaudio (só gravação; sem decodificador, motor ou grafo de nós).
#define MA_NO_DECODING
#define MA_NO_ENCODING
#define MA_NO_GENERATION
#define MA_NO_RESOURCE_MANAGER
#define MA_NO_NODE_GRAPH
#define MA_NO_ENGINE
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"
#include "aqc_capture.h"
#include <stdio.h>
#include <string.h>

struct aqc_capture {
    ma_context context;
    ma_device device;
    aqc_audio_cb cb;
    void *user;
};

int aqc_loopback_supported(void) {
#ifdef _WIN32
    return 1;
#else
    return 0;
#endif
}

static void copy_name(char *dst, const char *src) {
    strncpy(dst, src, 255);
    dst[255] = '\0';
}

int aqc_list_devices(aqc_device_info *out, int max) {
    ma_context ctx;
    if (ma_context_init(NULL, 0, NULL, &ctx) != MA_SUCCESS) return -1;
    ma_device_info *play = NULL, *cap = NULL;
    ma_uint32 nPlay = 0, nCap = 0;
    if (ma_context_get_devices(&ctx, &play, &nPlay, &cap, &nCap) != MA_SUCCESS) { ma_context_uninit(&ctx); return -1; }
    int n = 0;
    if (aqc_loopback_supported()) {
        for (ma_uint32 i = 0; i < nPlay && n < max; i++, n++) {
            copy_name(out[n].name, play[i].name);
            out[n].kind = 0; out[n].index = (int)i; out[n].isDefault = play[i].isDefault ? 1 : 0;
        }
    }
    for (ma_uint32 i = 0; i < nCap && n < max; i++, n++) {
        copy_name(out[n].name, cap[i].name);
        out[n].kind = 1; out[n].index = (int)i; out[n].isDefault = cap[i].isDefault ? 1 : 0;
    }
    ma_context_uninit(&ctx);
    return n;
}

static void on_data(ma_device *dev, void *output, const void *input, ma_uint32 frames) {
    (void)output;
    aqc_capture *c = (aqc_capture *)dev->pUserData;
    if (c && c->cb && input) c->cb(c->user, (const float *)input, frames, dev->capture.channels);
}

aqc_capture *aqc_open(int kind, int index, aqc_audio_cb cb, void *user,
                      unsigned int *outSampleRate, unsigned int *outChannels, char *err, int errLen) {
    aqc_capture *c = (aqc_capture *)calloc(1, sizeof(aqc_capture));
    if (!c) return NULL;
    c->cb = cb; c->user = user;
    if (ma_context_init(NULL, 0, NULL, &c->context) != MA_SUCCESS) {
        snprintf(err, errLen, "Não consegui iniciar o sistema de áudio.");
        free(c); return NULL;
    }
    ma_device_info *play = NULL, *cap = NULL;
    ma_uint32 nPlay = 0, nCap = 0;
    ma_context_get_devices(&c->context, &play, &nPlay, &cap, &nCap);

    ma_device_config cfg;
    if (kind == 0) {
        if (!aqc_loopback_supported()) {
            snprintf(err, errLen, "Gravar o som do sistema só funciona no Windows.");
            ma_context_uninit(&c->context); free(c); return NULL;
        }
        cfg = ma_device_config_init(ma_device_type_loopback);
        if (index >= 0 && (ma_uint32)index < nPlay) cfg.capture.pDeviceID = &play[index].id;   // saída a "escutar"
    } else {
        cfg = ma_device_config_init(ma_device_type_capture);
        if (index >= 0 && (ma_uint32)index < nCap) cfg.capture.pDeviceID = &cap[index].id;
    }
    cfg.capture.format = ma_format_f32;
    cfg.capture.channels = 2;          // mono vira estéreo (L = R); mais de 2 canais: miniaudio mistura
    cfg.sampleRate = 0;                // taxa nativa do dispositivo (normalmente 48 kHz)
    cfg.dataCallback = on_data;
    cfg.pUserData = c;
    if (ma_device_init(&c->context, &cfg, &c->device) != MA_SUCCESS) {
        snprintf(err, errLen, "Não consegui abrir o dispositivo de áudio.");
        ma_context_uninit(&c->context); free(c); return NULL;
    }
    if (outSampleRate) *outSampleRate = c->device.sampleRate;
    if (outChannels) *outChannels = c->device.capture.channels;
    if (ma_device_start(&c->device) != MA_SUCCESS) {
        snprintf(err, errLen, "O dispositivo de áudio não quis começar a gravar.");
        ma_device_uninit(&c->device); ma_context_uninit(&c->context); free(c); return NULL;
    }
    return c;
}

void aqc_close(aqc_capture *c) {
    if (!c) return;
    ma_device_uninit(&c->device);
    ma_context_uninit(&c->context);
    free(c);
}
