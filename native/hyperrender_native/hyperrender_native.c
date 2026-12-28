/*
 * SPDX-License-Identifier: MIT
 */

#include "hyperrender_native.h"
#include "usvk.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

static void copy_or_default_unit_vec3(const float in[3], float out[3], float dx, float dy, float dz) {
    float x = in[0], y = in[1], z = in[2];
    float len2 = x * x + y * y + z * z;
    if (isfinite(len2) && len2 > 1e-8f) {
        float inv = 1.0f / sqrtf(len2);
        out[0] = x * inv;
        out[1] = y * inv;
        out[2] = z * inv;
    } else {
        out[0] = dx;
        out[1] = dy;
        out[2] = dz;
    }
}

static HrDeviceInfo g_device;
static int32_t g_device_loaded = 0;
static HrLogCallback g_log_cb = NULL;

static void hr_log(int32_t severity, const char *msg) {
    if (g_log_cb && msg) g_log_cb(severity, msg);
}

static UsVkScalerId map_scaler(int32_t scaler) {
    switch (scaler) {
        case HR_SCALER_OFF:   return USVK_SCALER_OFF;
        case HR_SCALER_AUTO:  return USVK_SCALER_AUTO;
        case HR_SCALER_FSR1:  return USVK_SCALER_FSR1;
        case HR_SCALER_FSR3:  return USVK_SCALER_FSR3;
        case HR_SCALER_FSR4:  return USVK_SCALER_FSR4;
        case HR_SCALER_XESS:  return USVK_SCALER_XESS;
        case HR_SCALER_DLSS:  return USVK_SCALER_DLSS;
        case HR_SCALER_SGSR1: return USVK_SCALER_SGSR1;
        case HR_SCALER_SGSR2: return USVK_SCALER_SGSR2;
        case HR_SCALER_NIS:   return USVK_SCALER_NIS;
        case HR_SCALER_ASR:   return USVK_SCALER_ASR;
        case HR_SCALER_DLSS5: return USVK_SCALER_DLSS5;
        default:              return USVK_SCALER_OFF;
    }
}

static UsVkQualityPreset map_quality(int32_t quality) {
    switch (quality) {
        case HR_QUALITY_NATIVE_AA:         return USVK_QUALITY_NATIVE_AA;
        case HR_QUALITY_QUALITY:           return USVK_QUALITY_QUALITY;
        case HR_QUALITY_BALANCED:          return USVK_QUALITY_BALANCED;
        case HR_QUALITY_PERFORMANCE:       return USVK_QUALITY_PERFORMANCE;
        case HR_QUALITY_ULTRA_PERFORMANCE: return USVK_QUALITY_ULTRA_PERFORMANCE;
        default:                           return USVK_QUALITY_QUALITY;
    }
}

static UsVkImage to_usvk_image(const HrImage *img) {
    UsVkImage out;
    memset(&out, 0, sizeof(out));
    if (!img) return out;
    out.image = (VkImage)(uintptr_t)img->handle;
    out.view = (VkImageView)(uintptr_t)img->view;
    out.vkFormat = (VkFormat)img->vkFormat;
    out.format = usvkVkFormatToSurfaceFormat((VkFormat)img->vkFormat);
    out.extent.width = img->width;
    out.extent.height = img->height;
    out.mipLevels = 1u;
    out.layout = (UsVkImageLayout)img->layout;
    return out;
}

static UsVkFrameGenImage to_usvk_fg_image(const HrImage *img) {
    UsVkFrameGenImage out;
    memset(&out, 0, sizeof(out));
    if (!img) return out;
    out.image = (VkImage)(uintptr_t)img->handle;
    out.format = (VkFormat)img->vkFormat;
    out.width = img->width;
    out.height = img->height;
    out.layout = usvkImageLayoutToVkLayout((UsVkImageLayout)img->layout);
    out.usage = VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_STORAGE_BIT |
                VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    return out;
}

HR_API uint32_t hr_get_abi_version(void) {
    return HR_NATIVE_ABI_VERSION;
}

HR_API const char *hr_get_version(void) {
    return "0.1.0-dev (USVK " "2.1.0" ")";
}

HR_API void hr_set_log_callback(HrLogCallback callback) {
    g_log_cb = callback;
}

HR_API int32_t hr_load_device(const HrDeviceInfo *info) {
    if (!info || !info->instance || !info->physicalDevice || !info->device || !info->getDeviceProcAddr) {
        return -1;
    }
    g_device = *info;
    g_device_loaded = 1;
    return 0;
}

HR_API int32_t hr_probe_capabilities(uint64_t physicalDevice, HrCapabilities *outCaps) {
    if (!physicalDevice || !outCaps) return -1;
    memset(outCaps, 0, sizeof(*outCaps));

    UsVkGpuCapabilities caps;
    memset(&caps, 0, sizeof(caps));
    if (!usvkQueryDeviceCapabilities((VkPhysicalDevice)(uintptr_t)physicalDevice, &caps)) {
        hr_log(1, "usvkQueryDeviceCapabilities failed");
        return -2;
    }

    UsVkInstalledAssets assets;
    memset(&assets, 0, sizeof(assets));
    usvkProbeInstalledAssets(NULL, &assets);

    outCaps->vendorId = caps.vendorId;
    outCaps->deviceId = caps.deviceId;
    outCaps->apiVersion = caps.apiVersion;
    outCaps->hasDot4 = caps.supportsDot4 ? 1u : 0u;
    outCaps->hasCoopMat = caps.supportsCooperativeMatrix ? 1u : 0u;
    outCaps->hasFloat8 = caps.supportsFloat8 ? 1u : 0u;
    outCaps->hasFloat8CoopMat = caps.supportsFloat8CooperativeMatrix ? 1u : 0u;
    outCaps->supportsFsr3 = caps.supportsFsr3 ? 1u : 0u;
    outCaps->supportsFsr4Fp8 = caps.supportsFsr4Fp8 ? 1u : 0u;
    outCaps->supportsFsr4Int8Rdna3 = caps.supportsFsr4Rdna3 ? 1u : 0u;
    outCaps->supportsFsr4Int8Navi2 = caps.supportsFsr4Navi2 ? 1u : 0u;
    outCaps->supportsFsr4Lite = caps.supportsFsr4Lite ? 1u : 0u;
    outCaps->supportsXess = caps.supportsXessDp4a ? 1u : 0u;
    outCaps->supportsDlss4 = caps.supportsDlss4 ? 1u : 0u;
    outCaps->supportsFsr3Fg = 1u; /* Built-in Vulkan 1.2 FG */
    outCaps->supportsFsr4MlFg = caps.supportsFsr4Mlfg ? 1u : 0u;
    outCaps->supportsDlssFg = caps.supportsDlssFrameGen ? 1u : 0u;
    /* XeSS 1.3 Vulkan FG via USVK is gated strictly by INT8 dot product capability. */
    outCaps->supportsXessVkFg = (caps.supportsXessFrameGen && caps.supportsDot4) ? 1u : 0u;
#if defined(HYPERRENDER_HAS_DLSS5) && HYPERRENDER_HAS_DLSS5
    outCaps->supportsDlss5Build = 1u;
#else
    outCaps->supportsDlss5Build = 0u;
#endif
    /* Disabled stubs (non-Vulkan or OptiScaler-wrapped upstream). */
    outCaps->supportsAnrFg = 0u;
    outCaps->supportsAmdDlssNr = 0u;
    outCaps->supportsFsrRayRegen = 0u;

    outCaps->hasFsr4Assets = (assets.hasFsr4Fp8 || assets.hasFsr4Rdna3 || assets.hasFsr4Navi2 || assets.hasFsr4Lite) ? 1u : 0u;
    outCaps->hasXessAssets = assets.hasXessQuality1 ? 1u : 0u;
    outCaps->hasDlssAssets = (assets.hasDlssWeightsK || assets.hasDlssWeightsM || assets.hasDlssWeightsL) ? 1u : 0u;
    outCaps->hasFsr4MlFgAssets = assets.hasFsr4MlfgAssets ? 1u : 0u;
    outCaps->hasDlssFgAssets = assets.hasDlssFrameGenAssets ? 1u : 0u;
    outCaps->hasXessFgAssets = assets.hasXessFrameGenAssets ? 1u : 0u;

    snprintf(outCaps->deviceName, sizeof(outCaps->deviceName), "%s", caps.deviceName);

    /* Smart "Auto" policy:
     * - FSR 4 FP8 on FP8-capable GPUs with assets.
     * - Never auto-select FSR 4 INT8 on RDNA 2 or older (keep opt-in).
     * - Default to FSR 3.1.6 on non-FP8 / non-RTX GPUs. */
    if (caps.supportsFsr4Fp8 && assets.hasFsr4Fp8) {
        snprintf(outCaps->recommendedAutoScaler, sizeof(outCaps->recommendedAutoScaler), "%s", "fsr4_fp8");
    } else if (caps.supportsDlss4 && assets.hasDlssWeightsM) {
        snprintf(outCaps->recommendedAutoScaler, sizeof(outCaps->recommendedAutoScaler), "%s", "dlss");
    } else {
        snprintf(outCaps->recommendedAutoScaler, sizeof(outCaps->recommendedAutoScaler), "%s", "fsr3");
    }

    return 0;
}

HR_API int32_t hr_upscaler_get_jitter_phase_count(int32_t scaler, uint32_t renderWidth, uint32_t outputWidth) {
    return usvkUpscalerGetJitterPhaseCount(map_scaler(scaler), renderWidth, outputWidth);
}

HR_API int32_t hr_upscaler_get_jitter_offset(int32_t index, int32_t phaseCount, float *outX, float *outY) {
    return (int32_t)usvkUpscalerGetJitterOffset(index, phaseCount, outX, outY);
}

HR_API void *hr_upscaler_create(const HrUpscalerCreateInfo *info) {
    if (!g_device_loaded || !info) return NULL;

    /* Enforce DLSS 5 opt-in isolation (community-mirrored nvngx_dlssnr.dll). */
    if (info->scaler == HR_SCALER_DLSS5 && !info->dlss5OptIn) {
        hr_log(1, "DLSS 5 NR requested without r_dlss5_opt_in enabled; refusing creation.");
        return NULL;
    }

    UsVkUpscalerCreateInfo ci;
    memset(&ci, 0, sizeof(ci));
    ci.instance = (VkInstance)(uintptr_t)g_device.instance;
    ci.physicalDevice = (VkPhysicalDevice)(uintptr_t)g_device.physicalDevice;
    ci.device = (VkDevice)(uintptr_t)g_device.device;
    ci.graphicsQueue = (VkQueue)(uintptr_t)g_device.graphicsQueue;
    ci.queueFamilyIndex = g_device.queueFamilyIndex;
    ci.getDeviceProcAddr = (PFN_vkGetDeviceProcAddr)(uintptr_t)g_device.getDeviceProcAddr;

    UsVkScalerId scaler = map_scaler(info->scaler);
    if (scaler == USVK_SCALER_AUTO) {
        UsVkGpuCapabilities caps;
        UsVkInstalledAssets assets;
        memset(&caps, 0, sizeof(caps));
        memset(&assets, 0, sizeof(assets));
        usvkQueryDeviceCapabilities(ci.physicalDevice, &caps);
        usvkProbeInstalledAssets(NULL, &assets);
        if (caps.supportsFsr4Fp8 && assets.hasFsr4Fp8) scaler = USVK_SCALER_FSR4;
        else scaler = USVK_SCALER_FSR3;
    }

    ci.scaler = scaler;
    ci.quality = map_quality(info->quality);
    ci.maxRenderExtent.width = info->maxRenderWidth;
    ci.maxRenderExtent.height = info->maxRenderHeight;
    ci.maxOutputExtent.width = info->outputWidth;
    ci.maxOutputExtent.height = info->outputHeight;
    ci.colorFormat = (VkFormat)info->colorVkFormat;
    ci.flags = 0u;
    if (info->hdrInput) ci.flags |= USVK_UPSCALER_FLAG_HDR_INPUT;
    if (info->invertedDepth) ci.flags |= USVK_UPSCALER_FLAG_INVERTED_DEPTH;
    if (info->autoExposure) ci.flags |= USVK_UPSCALER_FLAG_AUTO_EXPOSURE;
    if (info->enableSharpening) ci.flags |= USVK_UPSCALER_FLAG_ENABLE_SHARPENING;
    ci.frameSlots = info->frameSlots > 0 ? info->frameSlots : 3u;

    char err[256] = {0};
    ci.errorText = err;
    ci.errorTextSize = sizeof(err);

    UsVkUpscalerContext *ctx = NULL;
    UsVkResult res = usvkUpscalerCreate(&ci, &ctx);
    if (res != USVK_OK || !ctx) {
        char diag[512];
        snprintf(diag, sizeof(diag),
                 "hr_upscaler_create failed: code=%d (%s) scaler=%d quality=%d render=%ux%u out=%ux%u fmt=%d detail=%s",
                 (int)res, usvkResultToString(res), info->scaler, info->quality,
                 info->maxRenderWidth, info->maxRenderHeight, info->outputWidth, info->outputHeight,
                 info->colorVkFormat, err[0] ? err : "(none)");
        hr_log(2, diag);
        return NULL;
    }
    return ctx;
}

HR_API int32_t hr_upscaler_dispatch(void *ctx, const HrUpscalerDispatchInfo *desc) {
    if (!ctx || !desc || !desc->commandBuffer) {
        hr_log(2, "hr_upscaler_dispatch failed: code=-1 (null ctx, desc, or commandBuffer)");
        return -1;
    }
    if (desc->motionVectorScaleX == 0.0f || desc->motionVectorScaleY == 0.0f ||
        !isfinite(desc->motionVectorScaleX) || !isfinite(desc->motionVectorScaleY)) {
        char diag[256];
        snprintf(diag, sizeof(diag),
                 "hr_upscaler_dispatch failed: code=-2 (invalid motionVectorScale=%g,%g) frame=%llu",
                 desc->motionVectorScaleX, desc->motionVectorScaleY, (unsigned long long)desc->frameIndex);
        hr_log(2, diag);
        return -2;
    }

    UsVkUpscalerDispatchDesc dd;
    memset(&dd, 0, sizeof(dd));
    dd.commandBuffer = (VkCommandBuffer)(uintptr_t)desc->commandBuffer;
    dd.color = to_usvk_image(&desc->color);
    dd.depth = to_usvk_image(&desc->depth);
    dd.motionVectors = to_usvk_image(&desc->motionVectors);
    dd.reactiveMask = to_usvk_image(&desc->reactiveMask);
    dd.output = to_usvk_image(&desc->output);
    dd.renderSize.width = desc->renderWidth;
    dd.renderSize.height = desc->renderHeight;
    dd.outputSize.width = desc->outputWidth;
    dd.outputSize.height = desc->outputHeight;
    dd.jitterOffset.x = desc->jitterX;
    dd.jitterOffset.y = desc->jitterY;
    dd.motionVectorScale.x = desc->motionVectorScaleX;
    dd.motionVectorScale.y = desc->motionVectorScaleY;
    dd.cameraNear = desc->cameraNear;
    dd.cameraFar = desc->cameraFar;
    dd.cameraFovVerticalRadians = desc->cameraFovVerticalRadians;
    dd.frameTimeMilliseconds = desc->frameTimeMs;
    dd.sharpness = desc->sharpness;
    dd.reset = desc->reset != 0;
    dd.frameIndex = desc->frameIndex;
    dd.frameSlot = desc->frameSlot;
    UsVkResult res = usvkUpscalerDispatch((UsVkUpscalerContext *)ctx, &dd);
    if (res != USVK_OK) {
        char diag[512];
        snprintf(diag, sizeof(diag),
                 "hr_upscaler_dispatch failed: code=%d (%s) frame=%llu render=%ux%u out=%ux%u colorFmt=%d(%ux%u) depthFmt=%d mvFmt=%d outFmt=%d(%ux%u) near=%g far=%g fov=%g dt=%g jitter=%g,%g",
                 (int)res, usvkResultToString(res), (unsigned long long)desc->frameIndex,
                 desc->renderWidth, desc->renderHeight, desc->outputWidth, desc->outputHeight,
                 desc->color.vkFormat, desc->color.width, desc->color.height,
                 desc->depth.vkFormat, desc->motionVectors.vkFormat,
                 desc->output.vkFormat, desc->output.width, desc->output.height,
                 desc->cameraNear, desc->cameraFar, desc->cameraFovVerticalRadians,
                 desc->frameTimeMs, desc->jitterX, desc->jitterY);
        hr_log(2, diag);
    }
    return (int32_t)res;
}

HR_API int32_t hr_upscaler_retire_frame(void *ctx, uint64_t completedFrameIndex) {
    if (!ctx) return -1;
    return (int32_t)usvkUpscalerRetireFrame((UsVkUpscalerContext *)ctx, completedFrameIndex);
}

HR_API void hr_upscaler_destroy(void *ctx) {
    if (ctx) usvkUpscalerDestroy((UsVkUpscalerContext *)ctx);
}

HR_API void *hr_framegen_create(const HrFrameGenCreateInfo *info) {
    if (!g_device_loaded || !info) return NULL;
    if (info->backend == HR_FG_ANR_STUB || info->backend == HR_FG_XEFG_DX12_STUB || info->backend == HR_FG_OFF) {
        return NULL;
    }

    UsVkFrameGenBackend backend = USVK_FRAMEGEN_BACKEND_FSR3;
    if (info->backend == HR_FG_FSR4_ML) backend = USVK_FRAMEGEN_BACKEND_FSR4_ML;
    else if (info->backend == HR_FG_DLSS) backend = USVK_FRAMEGEN_BACKEND_DLSS;
    else if (info->backend == HR_FG_XESS_VK) {
        UsVkGpuCapabilities caps;
        memset(&caps, 0, sizeof(caps));
        usvkQueryDeviceCapabilities((VkPhysicalDevice)(uintptr_t)g_device.physicalDevice, &caps);
        if (!caps.supportsDot4 || !caps.supportsXessFrameGen) {
            hr_log(1, "XeSS 1.3 Vulkan FG requires INT8 dot product support.");
            return NULL;
        }
        backend = USVK_FRAMEGEN_BACKEND_XESS;
    }

    UsVkFrameGenCreateInfo ci;
    memset(&ci, 0, sizeof(ci));
    ci.physicalDevice = (VkPhysicalDevice)(uintptr_t)g_device.physicalDevice;
    ci.device = (VkDevice)(uintptr_t)g_device.device;
    ci.maxRenderWidth = info->maxRenderWidth;
    ci.maxRenderHeight = info->maxRenderHeight;
    ci.displayWidth = info->displayWidth;
    ci.displayHeight = info->displayHeight;
    ci.colorFormat = (VkFormat)info->colorVkFormat;
    ci.backend = backend;
    if (info->invertedDepth) ci.flags |= USVK_FRAMEGEN_FLAG_DEPTH_INVERTED;
    if (info->linearColor) ci.flags |= USVK_FRAMEGEN_FLAG_LINEAR_COLOR;

    UsVkFrameGenContext *ctx = NULL;
    UsVkResult res = usvkFrameGenCreate(&ci, &ctx);
    if (res != USVK_OK || !ctx) {
        char diag[384];
        snprintf(diag, sizeof(diag),
                 "hr_framegen_create failed: code=%d (%s) backend=%d render=%ux%u display=%ux%u fmt=%d",
                 (int)res, usvkResultToString(res), info->backend,
                 info->maxRenderWidth, info->maxRenderHeight, info->displayWidth, info->displayHeight,
                 info->colorVkFormat);
        hr_log(2, diag);
        return NULL;
    }
    return ctx;
}

HR_API int32_t hr_framegen_prepare(void *ctx, const HrFrameGenPrepareInfo *desc) {
    if (!ctx || !desc || !desc->commandBuffer || desc->frameIndex == 0) {
        hr_log(2, "hr_framegen_prepare failed: code=-1 (null ctx/desc/commandBuffer or frameIndex==0)");
        return -1;
    }
    if (desc->motionVectorScaleX == 0.0f || desc->motionVectorScaleY == 0.0f ||
        !isfinite(desc->motionVectorScaleX) || !isfinite(desc->motionVectorScaleY)) {
        char diag[256];
        snprintf(diag, sizeof(diag),
                 "hr_framegen_prepare failed: code=-2 (invalid motionVectorScale=%g,%g) frame=%llu",
                 desc->motionVectorScaleX, desc->motionVectorScaleY, (unsigned long long)desc->frameIndex);
        hr_log(2, diag);
        return -2;
    }

    UsVkFrameGenPrepareDesc pd;
    memset(&pd, 0, sizeof(pd));
    pd.commandBuffer = (VkCommandBuffer)(uintptr_t)desc->commandBuffer;
    pd.frameIndex = desc->frameIndex;
    pd.renderWidth = desc->renderWidth;
    pd.renderHeight = desc->renderHeight;
    pd.jitterOffsetX = desc->jitterX;
    pd.jitterOffsetY = desc->jitterY;
    pd.motionVectorScaleX = desc->motionVectorScaleX;
    pd.motionVectorScaleY = desc->motionVectorScaleY;
    pd.frameTimeMilliseconds = desc->frameTimeMs;
    pd.cameraNear = desc->cameraNear;
    pd.cameraFar = desc->cameraFar;
    pd.viewSpaceToMeters = (isfinite(desc->viewSpaceToMeters) && desc->viewSpaceToMeters > 0.0f) ? desc->viewSpaceToMeters : 1.0f;
    pd.cameraVerticalFovRadians = desc->cameraFovVerticalRadians;
    pd.cameraPosition[0] = isfinite(desc->cameraPosition[0]) ? desc->cameraPosition[0] : 0.0f;
    pd.cameraPosition[1] = isfinite(desc->cameraPosition[1]) ? desc->cameraPosition[1] : 0.0f;
    pd.cameraPosition[2] = isfinite(desc->cameraPosition[2]) ? desc->cameraPosition[2] : 0.0f;
    copy_or_default_unit_vec3(desc->cameraUp, pd.cameraUp, 0.0f, 0.0f, 1.0f);
    copy_or_default_unit_vec3(desc->cameraRight, pd.cameraRight, 1.0f, 0.0f, 0.0f);
    copy_or_default_unit_vec3(desc->cameraForward, pd.cameraForward, 0.0f, 1.0f, 0.0f);
    pd.transferFunction = (UsVkFrameGenTransferFunction)desc->transferFunction;
    pd.minLuminance = desc->minLuminance;
    pd.maxLuminance = desc->maxLuminance;
    pd.reset = desc->reset != 0;
    pd.color = to_usvk_fg_image(&desc->color);
    pd.depth = to_usvk_fg_image(&desc->depth);
    pd.motionVectors = to_usvk_fg_image(&desc->motionVectors);
    UsVkResult res = usvkFrameGenPrepare((UsVkFrameGenContext *)ctx, &pd);
    if (res != USVK_OK) {
        char diag[512];
        snprintf(diag, sizeof(diag),
                 "hr_framegen_prepare failed: code=%d (%s) frame=%llu reset=%u render=%ux%u colorFmt=%d(%ux%u) depthFmt=%d(%ux%u) mvFmt=%d(%ux%u) near=%g far=%g fov=%g dt=%g xfer=%d lum=%g..%g (hint: prior un-dispatched frame must be retired first)",
                 (int)res, usvkResultToString(res), (unsigned long long)desc->frameIndex, desc->reset,
                 desc->renderWidth, desc->renderHeight,
                 desc->color.vkFormat, desc->color.width, desc->color.height,
                 desc->depth.vkFormat, desc->depth.width, desc->depth.height,
                 desc->motionVectors.vkFormat, desc->motionVectors.width, desc->motionVectors.height,
                 desc->cameraNear, desc->cameraFar, desc->cameraFovVerticalRadians,
                 desc->frameTimeMs, desc->transferFunction, desc->minLuminance, desc->maxLuminance);
        hr_log(2, diag);
    }
    return (int32_t)res;
}

HR_API int32_t hr_framegen_dispatch(void *ctx, const HrFrameGenDispatchInfo *desc) {
    if (!ctx || !desc || !desc->commandBuffer || desc->frameIndex == 0) {
        hr_log(2, "hr_framegen_dispatch failed: code=-1 (null ctx/desc/commandBuffer or frameIndex==0)");
        return -1;
    }

    UsVkFrameGenDispatchDesc dd;
    memset(&dd, 0, sizeof(dd));
    dd.commandBuffer = (VkCommandBuffer)(uintptr_t)desc->commandBuffer;
    dd.frameIndex = desc->frameIndex;
    dd.displayWidth = desc->displayWidth;
    dd.displayHeight = desc->displayHeight;
    dd.interpolationWidth = desc->displayWidth;
    dd.interpolationHeight = desc->displayHeight;
    dd.frameTimeMilliseconds = desc->frameTimeMs;
    dd.cameraNear = desc->cameraNear;
    dd.cameraFar = desc->cameraFar;
    dd.viewSpaceToMeters = (isfinite(desc->viewSpaceToMeters) && desc->viewSpaceToMeters > 0.0f) ? desc->viewSpaceToMeters : 1.0f;
    dd.cameraVerticalFovRadians = desc->cameraFovVerticalRadians;
    dd.transferFunction = (UsVkFrameGenTransferFunction)desc->transferFunction;
    dd.minLuminance = desc->minLuminance;
    dd.maxLuminance = desc->maxLuminance;
    dd.reset = desc->reset != 0;
    dd.interpolationPhase = desc->interpolationPhase;
    dd.color = to_usvk_fg_image(&desc->color);
    dd.output = to_usvk_fg_image(&desc->output);
    UsVkResult res = usvkFrameGenDispatch((UsVkFrameGenContext *)ctx, &dd);
    if (res != USVK_OK) {
        char diag[512];
        snprintf(diag, sizeof(diag),
                 "hr_framegen_dispatch failed: code=%d (%s) frame=%llu phase=%g display=%ux%u colorFmt=%d(%ux%u) outFmt=%d(%ux%u) near=%g far=%g fov=%g dt=%g xfer=%d lum=%g..%g",
                 (int)res, usvkResultToString(res), (unsigned long long)desc->frameIndex,
                 desc->interpolationPhase, desc->displayWidth, desc->displayHeight,
                 desc->color.vkFormat, desc->color.width, desc->color.height,
                 desc->output.vkFormat, desc->output.width, desc->output.height,
                 desc->cameraNear, desc->cameraFar, desc->cameraFovVerticalRadians,
                 desc->frameTimeMs, desc->transferFunction, desc->minLuminance, desc->maxLuminance);
        hr_log(2, diag);
    }
    return (int32_t)res;
}

HR_API int32_t hr_framegen_retire_frame(void *ctx, uint64_t completedFrameIndex) {
    if (!ctx) return -1;
    return (int32_t)usvkFrameGenRetireFrame((UsVkFrameGenContext *)ctx, completedFrameIndex);
}

HR_API void hr_framegen_destroy(void *ctx) {
    if (ctx) usvkFrameGenDestroy((UsVkFrameGenContext *)ctx);
}
