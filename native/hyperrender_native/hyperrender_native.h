/*
 * SPDX-License-Identifier: MIT
 *
 * Thin cross-platform C ABI bridge for s&box (Borealis / Vulkan).
 * Wraps UniversalScalers-Vulkan (MIT C11) with zero proprietary vendor code
 * compiled into libhyperrender_native.so / hyperrender_native.dll.
 */

#ifndef HYPERRENDER_NATIVE_H
#define HYPERRENDER_NATIVE_H

#include <stdint.h>

#ifdef _WIN32
  #ifdef HYPERRENDER_NATIVE_EXPORTS
    #define HR_API __declspec(dllexport)
  #else
    #define HR_API __declspec(dllimport)
  #endif
#else
  #define HR_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define HR_NATIVE_ABI_VERSION 5u

typedef enum HrScalerKind {
    HR_SCALER_OFF = 0,
    HR_SCALER_AUTO = 1,
    HR_SCALER_FSR1 = 2,
    HR_SCALER_FSR3 = 3,
    HR_SCALER_FSR4 = 4,
    HR_SCALER_XESS = 5,
    HR_SCALER_DLSS = 6,
    HR_SCALER_SGSR1 = 7,
    HR_SCALER_SGSR2 = 8,
    HR_SCALER_NIS = 9,
    HR_SCALER_ASR = 10,
    HR_SCALER_DLSS5 = 11
} HrScalerKind;

typedef enum HrQualityPreset {
    HR_QUALITY_NATIVE_AA = 0,
    HR_QUALITY_QUALITY = 1,
    HR_QUALITY_BALANCED = 2,
    HR_QUALITY_PERFORMANCE = 3,
    HR_QUALITY_ULTRA_PERFORMANCE = 4
} HrQualityPreset;

typedef enum HrFrameGenBackend {
    HR_FG_OFF = 0,
    HR_FG_AUTO = 1,
    HR_FG_FSR3 = 2,
    HR_FG_FSR4_ML = 3,
    HR_FG_DLSS = 4,
    HR_FG_XESS_VK = 5,   /* USVK XeSS 1.3 FG over Vulkan INT8 dot products */
    HR_FG_ANR_STUB = 6,  /* Disabled stub: ANR V.B20 is D3D12+OptiScaler only */
    HR_FG_XEFG_DX12_STUB = 7 /* Disabled stub: official libxess_fg.dll is DX12 only */
} HrFrameGenBackend;

typedef struct HrDeviceInfo {
    uint64_t instance;
    uint64_t physicalDevice;
    uint64_t device;
    uint64_t graphicsQueue;
    uint32_t queueFamilyIndex;
    uint64_t getInstanceProcAddr;
    uint64_t getDeviceProcAddr;
} HrDeviceInfo;

typedef struct HrCapabilities {
    uint32_t vendorId;
    uint32_t deviceId;
    uint32_t apiVersion;
    uint32_t hasDot4;
    uint32_t hasCoopMat;
    uint32_t hasFloat8;
    uint32_t hasFloat8CoopMat;
    uint32_t supportsFsr3;
    uint32_t supportsFsr4Fp8;
    uint32_t supportsFsr4Int8Rdna3;
    uint32_t supportsFsr4Int8Navi2;
    uint32_t supportsFsr4Lite;
    uint32_t supportsXess;
    uint32_t supportsDlss4;
    uint32_t supportsFsr3Fg;
    uint32_t supportsFsr4MlFg;
    uint32_t supportsDlssFg;
    uint32_t supportsXessVkFg;   /* Gated by INT8 dot product capability */
    uint32_t supportsDlss5Build; /* 1 only when built with -DHYPERRENDER_ENABLE_DLSS5=ON */
    uint32_t supportsAnrFg;      /* Always 0 until standalone Vulkan non-OptiScaler build ships */
    uint32_t supportsAmdDlssNr;  /* Always 0 until DX12->Vulkan parity ships */
    uint32_t supportsFsrRayRegen;/* Always 0 until DX12->Vulkan parity ships */
    uint32_t hasFsr4Assets;
    uint32_t hasXessAssets;
    uint32_t hasDlssAssets;
    uint32_t hasFsr4MlFgAssets;
    uint32_t hasDlssFgAssets;
    uint32_t hasXessFgAssets;
    char deviceName[256];
    char recommendedAutoScaler[32];
} HrCapabilities;

typedef struct HrImage {
    uint64_t handle;
    uint64_t view;
    int32_t vkFormat;
    uint32_t width;
    uint32_t height;
    int32_t layout; /* UsVkImageLayout */
} HrImage;

typedef struct HrUpscalerCreateInfo {
    int32_t scaler;        /* HrScalerKind */
    int32_t quality;       /* HrQualityPreset */
    uint32_t maxRenderWidth;
    uint32_t maxRenderHeight;
    uint32_t outputWidth;
    uint32_t outputHeight;
    int32_t colorVkFormat;
    uint32_t hdrInput;
    uint32_t invertedDepth;
    uint32_t autoExposure;
    uint32_t enableSharpening;
    uint32_t dlss5OptIn;   /* Must be 1 to allow HR_SCALER_DLSS5 */
    uint32_t frameSlots;
} HrUpscalerCreateInfo;

typedef struct HrUpscalerDispatchInfo {
    uint64_t commandBuffer;
    HrImage color;
    HrImage depth;
    HrImage motionVectors;
    HrImage reactiveMask;
    HrImage transparencyAndComposition;
    HrImage output;
    uint32_t renderWidth;
    uint32_t renderHeight;
    uint32_t outputWidth;
    uint32_t outputHeight;
    float jitterX;
    float jitterY;
    float motionVectorScaleX; /* Must be non-zero (prev-minus-curr) */
    float motionVectorScaleY;
    float cameraNear;
    float cameraFar;
    float cameraFovVerticalRadians;
    float frameTimeMs;
    float sharpness;
    uint32_t reset;
    uint64_t frameIndex;      /* Monotonic rendered frame ID >= 1 */
    uint32_t frameSlot;
} HrUpscalerDispatchInfo;

typedef struct HrFrameGenCreateInfo {
    int32_t backend;       /* HrFrameGenBackend */
    uint32_t maxRenderWidth;
    uint32_t maxRenderHeight;
    uint32_t displayWidth;
    uint32_t displayHeight;
    int32_t colorVkFormat;
    uint32_t invertedDepth;
    uint32_t linearColor;
} HrFrameGenCreateInfo;

typedef struct HrFrameGenPrepareInfo {
    uint64_t commandBuffer;
    uint64_t frameIndex;   /* Rendered frame ID >= 1 (never interpolated) */
    uint32_t renderWidth;
    uint32_t renderHeight;
    float jitterX;
    float jitterY;
    float motionVectorScaleX;
    float motionVectorScaleY;
    float frameTimeMs;
    float cameraNear;
    float cameraFar;
    float viewSpaceToMeters;
    float cameraFovVerticalRadians;
    float cameraPosition[3];
    float cameraUp[3];
    float cameraRight[3];
    float cameraForward[3];
    int32_t transferFunction; /* 0=sRGB, 1=Gamma2.2, 2=PQ, 3=scRGB */
    float minLuminance;
    float maxLuminance;
    uint32_t reset;
    HrImage color;
    HrImage depth;
    HrImage motionVectors;
} HrFrameGenPrepareInfo;

typedef struct HrFrameGenDispatchInfo {
    uint64_t commandBuffer;
    uint64_t frameIndex;   /* Rendered frame ID >= 1 */
    uint32_t displayWidth;
    uint32_t displayHeight;
    float frameTimeMs;
    float cameraNear;
    float cameraFar;
    float viewSpaceToMeters;
    float cameraFovVerticalRadians;
    int32_t transferFunction;
    float minLuminance;
    float maxLuminance;
    uint32_t reset;
    float interpolationPhase;
    HrImage color;
    HrImage output;
} HrFrameGenDispatchInfo;

typedef void (*HrLogCallback)(int32_t severity, const char *message);

typedef struct HrUpscalerStatus {
    int32_t requestedScaler;
    int32_t activeScaler;
    uint32_t ready;
    uint32_t usedFallback;
    uint32_t traits;
    char reason[160];
} HrUpscalerStatus;

typedef struct HrReactiveMaskDispatchInfo {
    uint64_t commandBuffer;
    HrImage preTransparent;
    HrImage postTransparent;
    HrImage reactiveMask;
    HrImage transparencyMask;
    uint32_t width;
    uint32_t height;
    float threshold;
    float maxReactive;
    uint32_t frameSlot;
} HrReactiveMaskDispatchInfo;

HR_API uint32_t hr_get_abi_version(void);
HR_API const char *hr_get_version(void);
HR_API void hr_set_log_callback(HrLogCallback callback);
HR_API int32_t hr_load_device(const HrDeviceInfo *info);
HR_API int32_t hr_probe_capabilities(uint64_t physicalDevice, HrCapabilities *outCaps);

HR_API int32_t hr_upscaler_get_jitter_phase_count(int32_t scaler, uint32_t renderWidth, uint32_t outputWidth);
HR_API int32_t hr_upscaler_get_jitter_offset(int32_t index, int32_t phaseCount, float *outX, float *outY);
HR_API void *hr_upscaler_create(const HrUpscalerCreateInfo *info);
HR_API int32_t hr_upscaler_dispatch(void *ctx, const HrUpscalerDispatchInfo *desc);
HR_API int32_t hr_upscaler_get_status(void *ctx, HrUpscalerStatus *outStatus);
HR_API int32_t hr_upscaler_retire_frame(void *ctx, uint64_t completedFrameIndex);
HR_API void hr_upscaler_destroy(void *ctx);

typedef struct HrHdrEncodeDispatchInfo {
    uint64_t commandBuffer;
    HrImage scene;
    HrImage overlay;
    HrImage output;
    uint32_t width;
    uint32_t height;
    uint32_t encodeMode;    /* 0=SDR passthrough, 1=HDR10 PQ BT.2020, 2=scRGB linear FP16 */
    uint32_t overlayMode;   /* 0=none, 1=straight sRGB alpha, 2=premultiplied sRGB alpha */
    float paperWhiteNits;
    float peakNits;
    uint32_t tonemapMode;   /* 0=passthrough+soft-knee, 1=AgX HDR, 2=ACES HDR, 3=SoftKnee HDR */
    uint32_t debugMode;     /* 0=Off, 1=Nit heatmap, 2=Pre-tonemap raw scene scope, 3=Gamut/NaN check */
    uint32_t frameSlot;
} HrHdrEncodeDispatchInfo;

HR_API void *hr_reactive_mask_create(void);
HR_API int32_t hr_reactive_mask_dispatch(void *ctx, const HrReactiveMaskDispatchInfo *desc);
HR_API void hr_reactive_mask_destroy(void *ctx);

HR_API void *hr_hdr_encode_create(void);
HR_API int32_t hr_hdr_encode_dispatch(void *ctx, const HrHdrEncodeDispatchInfo *desc);
HR_API void hr_hdr_encode_destroy(void *ctx);

HR_API void *hr_framegen_create(const HrFrameGenCreateInfo *info);
HR_API int32_t hr_framegen_prepare(void *ctx, const HrFrameGenPrepareInfo *desc);
HR_API int32_t hr_framegen_dispatch(void *ctx, const HrFrameGenDispatchInfo *desc);
HR_API int32_t hr_framegen_retire_frame(void *ctx, uint64_t completedFrameIndex);
HR_API void hr_framegen_destroy(void *ctx);

#ifdef __cplusplus
}
#endif

#endif /* HYPERRENDER_NATIVE_H */
