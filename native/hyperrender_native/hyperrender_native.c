/*
 * SPDX-License-Identifier: MIT
 */

#include "hyperrender_native.h"
#include "reactive_mask_spv.h"
#include "hdr_encode_spv.h"
#include "usvk.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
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
static UsVkAssets *g_assets = NULL;
static int32_t g_assets_tried = 0;

static void hr_close_assets(void) {
    if (g_assets) {
        usvkAssetsClose(g_assets);
        g_assets = NULL;
    }
    g_assets_tried = 0;
}

static const UsVkAssetLoader *hr_asset_loader(void) {
    if (!g_assets && !g_assets_tried) {
        g_assets_tried = 1;
        UsVkAssetsInfo ai;
        memset(&ai, 0, sizeof(ai));
        ai.application = "sbox-hyperrender";
        if (usvkAssetsOpen(&ai, &g_assets) == USVK_OK && g_assets) {
            atexit(hr_close_assets);
        } else {
            g_assets = NULL;
        }
    }
    return g_assets ? usvkAssetsGetLoader(g_assets) : NULL;
}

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

static int32_t unmap_scaler(UsVkScalerId scaler) {
    switch (scaler) {
        case USVK_SCALER_OFF:   return HR_SCALER_OFF;
        case USVK_SCALER_AUTO:  return HR_SCALER_AUTO;
        case USVK_SCALER_FSR1:  return HR_SCALER_FSR1;
        case USVK_SCALER_FSR3:  return HR_SCALER_FSR3;
        case USVK_SCALER_FSR4:  return HR_SCALER_FSR4;
        case USVK_SCALER_XESS:  return HR_SCALER_XESS;
        case USVK_SCALER_DLSS:  return HR_SCALER_DLSS;
        case USVK_SCALER_SGSR1: return HR_SCALER_SGSR1;
        case USVK_SCALER_SGSR2: return HR_SCALER_SGSR2;
        case USVK_SCALER_NIS:   return HR_SCALER_NIS;
        case USVK_SCALER_ASR:   return HR_SCALER_ASR;
        case USVK_SCALER_DLSS5: return HR_SCALER_DLSS5;
        default:                return HR_SCALER_OFF;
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
    usvkProbeInstalledAssets(hr_asset_loader(), &assets);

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
     * - DLSS on NVIDIA GPUs with assets (never auto-select DLSS on AMD/Intel).
     * - Never auto-select FSR 4 INT8 on RDNA 2 or older (keep opt-in).
     * - Default to FSR 3.1.6 on non-FP8 / non-RTX GPUs. */
    if (caps.supportsFsr4Fp8 && assets.hasFsr4Fp8) {
        snprintf(outCaps->recommendedAutoScaler, sizeof(outCaps->recommendedAutoScaler), "%s", "fsr4_fp8");
    } else if (caps.vendorId == 0x10DE && caps.supportsDlss4 && assets.hasDlssWeightsM) {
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
        usvkProbeInstalledAssets(hr_asset_loader(), &assets);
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
    ci.assetLoader = hr_asset_loader();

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
    dd.transparencyAndComposition = to_usvk_image(&desc->transparencyAndComposition);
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

HR_API int32_t hr_upscaler_get_status(void *ctx, HrUpscalerStatus *outStatus) {
    if (!ctx || !outStatus) return -1;
    memset(outStatus, 0, sizeof(*outStatus));
    UsVkUpscalerStatus st;
    memset(&st, 0, sizeof(st));
    UsVkResult res = usvkUpscalerGetStatus((const UsVkUpscalerContext *)ctx, &st);
    if (res != USVK_OK) return (int32_t)res;
    outStatus->requestedScaler = unmap_scaler(st.requestedScaler);
    outStatus->activeScaler = unmap_scaler(st.activeScaler);
    outStatus->ready = st.ready ? 1u : 0u;
    outStatus->usedFallback = st.usedFallback ? 1u : 0u;
    outStatus->traits = st.traits;
    snprintf(outStatus->reason, sizeof(outStatus->reason), "%s", st.reason);
    return 0;
}

HR_API int32_t hr_upscaler_retire_frame(void *ctx, uint64_t completedFrameIndex) {
    if (!ctx) return -1;
    return (int32_t)usvkUpscalerRetireFrame((UsVkUpscalerContext *)ctx, completedFrameIndex);
}

HR_API void hr_upscaler_destroy(void *ctx) {
    if (ctx) usvkUpscalerDestroy((UsVkUpscalerContext *)ctx);
}

/* ---- Lightweight auto-reactive / T&C mask compute pipeline (embedded SPIR-V) ---- */
#define HR_RM_SETS 8u

typedef struct HrReactiveMaskCtx {
    VkDevice device;
    VkSampler sampler;
    VkDescriptorSetLayout setLayout;
    VkPipelineLayout pipelineLayout;
    VkPipeline pipeline;
    VkDescriptorPool pool;
    VkDescriptorSet sets[HR_RM_SETS];
    PFN_vkCreateSampler createSampler;
    PFN_vkDestroySampler destroySampler;
    PFN_vkCreateShaderModule createShaderModule;
    PFN_vkDestroyShaderModule destroyShaderModule;
    PFN_vkCreateDescriptorSetLayout createSetLayout;
    PFN_vkDestroyDescriptorSetLayout destroySetLayout;
    PFN_vkCreatePipelineLayout createPipelineLayout;
    PFN_vkDestroyPipelineLayout destroyPipelineLayout;
    PFN_vkCreateComputePipelines createComputePipelines;
    PFN_vkDestroyPipeline destroyPipeline;
    PFN_vkCreateDescriptorPool createPool;
    PFN_vkDestroyDescriptorPool destroyPool;
    PFN_vkAllocateDescriptorSets allocSets;
    PFN_vkUpdateDescriptorSets updateSets;
    PFN_vkCmdBindPipeline cmdBindPipeline;
    PFN_vkCmdBindDescriptorSets cmdBindSets;
    PFN_vkCmdPushConstants cmdPushConstants;
    PFN_vkCmdDispatch cmdDispatch;
    PFN_vkCmdPipelineBarrier cmdBarrier;
} HrReactiveMaskCtx;

typedef struct HrReactiveMaskPush {
    uint32_t width;
    uint32_t height;
    float threshold;
    float maxReactive;
} HrReactiveMaskPush;

HR_API void *hr_reactive_mask_create(void) {
    if (!g_device_loaded) return NULL;
    PFN_vkGetDeviceProcAddr gdpa = (PFN_vkGetDeviceProcAddr)(uintptr_t)g_device.getDeviceProcAddr;
    VkDevice dev = (VkDevice)(uintptr_t)g_device.device;
    HrReactiveMaskCtx *c = (HrReactiveMaskCtx *)calloc(1, sizeof(*c));
    if (!c) return NULL;
    c->device = dev;

    c->createSampler = (PFN_vkCreateSampler)gdpa(dev, "vkCreateSampler");
    c->destroySampler = (PFN_vkDestroySampler)gdpa(dev, "vkDestroySampler");
    c->createShaderModule = (PFN_vkCreateShaderModule)gdpa(dev, "vkCreateShaderModule");
    c->destroyShaderModule = (PFN_vkDestroyShaderModule)gdpa(dev, "vkDestroyShaderModule");
    c->createSetLayout = (PFN_vkCreateDescriptorSetLayout)gdpa(dev, "vkCreateDescriptorSetLayout");
    c->destroySetLayout = (PFN_vkDestroyDescriptorSetLayout)gdpa(dev, "vkDestroyDescriptorSetLayout");
    c->createPipelineLayout = (PFN_vkCreatePipelineLayout)gdpa(dev, "vkCreatePipelineLayout");
    c->destroyPipelineLayout = (PFN_vkDestroyPipelineLayout)gdpa(dev, "vkDestroyPipelineLayout");
    c->createComputePipelines = (PFN_vkCreateComputePipelines)gdpa(dev, "vkCreateComputePipelines");
    c->destroyPipeline = (PFN_vkDestroyPipeline)gdpa(dev, "vkDestroyPipeline");
    c->createPool = (PFN_vkCreateDescriptorPool)gdpa(dev, "vkCreateDescriptorPool");
    c->destroyPool = (PFN_vkDestroyDescriptorPool)gdpa(dev, "vkDestroyDescriptorPool");
    c->allocSets = (PFN_vkAllocateDescriptorSets)gdpa(dev, "vkAllocateDescriptorSets");
    c->updateSets = (PFN_vkUpdateDescriptorSets)gdpa(dev, "vkUpdateDescriptorSets");
    c->cmdBindPipeline = (PFN_vkCmdBindPipeline)gdpa(dev, "vkCmdBindPipeline");
    c->cmdBindSets = (PFN_vkCmdBindDescriptorSets)gdpa(dev, "vkCmdBindDescriptorSets");
    c->cmdPushConstants = (PFN_vkCmdPushConstants)gdpa(dev, "vkCmdPushConstants");
    c->cmdDispatch = (PFN_vkCmdDispatch)gdpa(dev, "vkCmdDispatch");
    c->cmdBarrier = (PFN_vkCmdPipelineBarrier)gdpa(dev, "vkCmdPipelineBarrier");

    if (!c->createSampler || !c->createShaderModule || !c->createSetLayout || !c->createPipelineLayout ||
        !c->createComputePipelines || !c->createPool || !c->allocSets || !c->updateSets ||
        !c->cmdBindPipeline || !c->cmdBindSets || !c->cmdPushConstants || !c->cmdDispatch || !c->cmdBarrier) {
        hr_log(2, "hr_reactive_mask_create failed: missing core Vulkan entry points");
        free(c);
        return NULL;
    }

    VkSamplerCreateInfo sampInfo;
    memset(&sampInfo, 0, sizeof(sampInfo));
    sampInfo.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
    sampInfo.magFilter = VK_FILTER_LINEAR;
    sampInfo.minFilter = VK_FILTER_LINEAR;
    sampInfo.addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sampInfo.addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sampInfo.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    if (c->createSampler(dev, &sampInfo, NULL, &c->sampler) != VK_SUCCESS) {
        hr_reactive_mask_destroy(c);
        return NULL;
    }

    VkDescriptorSetLayoutBinding bindings[4];
    memset(bindings, 0, sizeof(bindings));
    for (uint32_t i = 0; i < 2; i++) {
        bindings[i].binding = i;
        bindings[i].descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
        bindings[i].descriptorCount = 1u;
        bindings[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    }
    for (uint32_t i = 2; i < 4; i++) {
        bindings[i].binding = i;
        bindings[i].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
        bindings[i].descriptorCount = 1u;
        bindings[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    }

    VkDescriptorSetLayoutCreateInfo dslInfo;
    memset(&dslInfo, 0, sizeof(dslInfo));
    dslInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    dslInfo.bindingCount = 4u;
    dslInfo.pBindings = bindings;
    if (c->createSetLayout(dev, &dslInfo, NULL, &c->setLayout) != VK_SUCCESS) {
        hr_reactive_mask_destroy(c);
        return NULL;
    }

    VkPushConstantRange pcRange;
    pcRange.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    pcRange.offset = 0u;
    pcRange.size = sizeof(HrReactiveMaskPush);

    VkPipelineLayoutCreateInfo plInfo;
    memset(&plInfo, 0, sizeof(plInfo));
    plInfo.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    plInfo.setLayoutCount = 1u;
    plInfo.pSetLayouts = &c->setLayout;
    plInfo.pushConstantRangeCount = 1u;
    plInfo.pPushConstantRanges = &pcRange;
    if (c->createPipelineLayout(dev, &plInfo, NULL, &c->pipelineLayout) != VK_SUCCESS) {
        hr_reactive_mask_destroy(c);
        return NULL;
    }

    VkShaderModuleCreateInfo smInfo;
    memset(&smInfo, 0, sizeof(smInfo));
    smInfo.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    smInfo.codeSize = sizeof(kReactiveMaskSpv);
    smInfo.pCode = kReactiveMaskSpv;
    VkShaderModule module = VK_NULL_HANDLE;
    if (c->createShaderModule(dev, &smInfo, NULL, &module) != VK_SUCCESS) {
        hr_reactive_mask_destroy(c);
        return NULL;
    }

    VkComputePipelineCreateInfo cpInfo;
    memset(&cpInfo, 0, sizeof(cpInfo));
    cpInfo.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
    cpInfo.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    cpInfo.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
    cpInfo.stage.module = module;
    cpInfo.stage.pName = "main";
    cpInfo.layout = c->pipelineLayout;
    VkResult pr = c->createComputePipelines(dev, VK_NULL_HANDLE, 1u, &cpInfo, NULL, &c->pipeline);
    c->destroyShaderModule(dev, module, NULL);
    if (pr != VK_SUCCESS) {
        hr_reactive_mask_destroy(c);
        return NULL;
    }

    VkDescriptorPoolSize poolSizes[2];
    poolSizes[0].type = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    poolSizes[0].descriptorCount = 2u * HR_RM_SETS;
    poolSizes[1].type = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
    poolSizes[1].descriptorCount = 2u * HR_RM_SETS;
    VkDescriptorPoolCreateInfo poolInfo;
    memset(&poolInfo, 0, sizeof(poolInfo));
    poolInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    poolInfo.maxSets = HR_RM_SETS;
    poolInfo.poolSizeCount = 2u;
    poolInfo.pPoolSizes = poolSizes;
    if (c->createPool(dev, &poolInfo, NULL, &c->pool) != VK_SUCCESS) {
        hr_reactive_mask_destroy(c);
        return NULL;
    }

    VkDescriptorSetLayout layouts[HR_RM_SETS];
    for (uint32_t i = 0; i < HR_RM_SETS; i++) layouts[i] = c->setLayout;
    VkDescriptorSetAllocateInfo allocInfo;
    memset(&allocInfo, 0, sizeof(allocInfo));
    allocInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    allocInfo.descriptorPool = c->pool;
    allocInfo.descriptorSetCount = HR_RM_SETS;
    allocInfo.pSetLayouts = layouts;
    if (c->allocSets(dev, &allocInfo, c->sets) != VK_SUCCESS) {
        hr_reactive_mask_destroy(c);
        return NULL;
    }

    return c;
}

HR_API int32_t hr_reactive_mask_dispatch(void *ctx, const HrReactiveMaskDispatchInfo *desc) {
    if (!ctx || !desc || !desc->commandBuffer || desc->width == 0 || desc->height == 0 ||
        !desc->preTransparent.view || !desc->postTransparent.view ||
        !desc->reactiveMask.view || !desc->transparencyMask.view) {
        hr_log(2, "hr_reactive_mask_dispatch failed: invalid arguments or null image view");
        return -1;
    }

    HrReactiveMaskCtx *c = (HrReactiveMaskCtx *)ctx;
    VkCommandBuffer cmd = (VkCommandBuffer)(uintptr_t)desc->commandBuffer;
    VkDescriptorSet set = c->sets[desc->frameSlot % HR_RM_SETS];

    VkDescriptorImageInfo imgs[4];
    memset(imgs, 0, sizeof(imgs));
    imgs[0].sampler = c->sampler;
    imgs[0].imageView = (VkImageView)(uintptr_t)desc->preTransparent.view;
    imgs[0].imageLayout = VK_IMAGE_LAYOUT_GENERAL;
    imgs[1].sampler = c->sampler;
    imgs[1].imageView = (VkImageView)(uintptr_t)desc->postTransparent.view;
    imgs[1].imageLayout = VK_IMAGE_LAYOUT_GENERAL;
    imgs[2].imageView = (VkImageView)(uintptr_t)desc->reactiveMask.view;
    imgs[2].imageLayout = VK_IMAGE_LAYOUT_GENERAL;
    imgs[3].imageView = (VkImageView)(uintptr_t)desc->transparencyMask.view;
    imgs[3].imageLayout = VK_IMAGE_LAYOUT_GENERAL;

    VkWriteDescriptorSet writes[4];
    memset(writes, 0, sizeof(writes));
    for (uint32_t i = 0; i < 4; i++) {
        writes[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
        writes[i].dstSet = set;
        writes[i].dstBinding = i;
        writes[i].descriptorCount = 1u;
        writes[i].descriptorType = i < 2 ? VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER : VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
        writes[i].pImageInfo = &imgs[i];
    }
    c->updateSets(c->device, 4u, writes, 0u, NULL);

    HrReactiveMaskPush push;
    push.width = desc->width;
    push.height = desc->height;
    push.threshold = (isfinite(desc->threshold) && desc->threshold >= 0.0f) ? desc->threshold : 0.04f;
    push.maxReactive = (isfinite(desc->maxReactive) && desc->maxReactive > 0.0f) ? fminf(desc->maxReactive, 0.9f) : 0.9f;

    c->cmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, c->pipeline);
    c->cmdBindSets(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, c->pipelineLayout, 0u, 1u, &set, 0u, NULL);
    c->cmdPushConstants(cmd, c->pipelineLayout, VK_SHADER_STAGE_COMPUTE_BIT, 0u, sizeof(push), &push);
    c->cmdDispatch(cmd, (desc->width + 7u) / 8u, (desc->height + 7u) / 8u, 1u);

    /* Ensure mask writes are visible to subsequent upscaler compute reads. */
    VkImageMemoryBarrier barriers[2];
    memset(barriers, 0, sizeof(barriers));
    VkImage targets[2] = {
        (VkImage)(uintptr_t)desc->reactiveMask.handle,
        (VkImage)(uintptr_t)desc->transparencyMask.handle
    };
    for (int i = 0; i < 2; i++) {
        barriers[i].sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        barriers[i].srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT;
        barriers[i].dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT;
        barriers[i].oldLayout = VK_IMAGE_LAYOUT_GENERAL;
        barriers[i].newLayout = VK_IMAGE_LAYOUT_GENERAL;
        barriers[i].srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        barriers[i].dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        barriers[i].image = targets[i];
        barriers[i].subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
        barriers[i].subresourceRange.levelCount = 1u;
        barriers[i].subresourceRange.layerCount = 1u;
    }
    c->cmdBarrier(cmd, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                  0u, 0u, NULL, 0u, NULL, 2u, barriers);
    return 0;
}

HR_API void hr_reactive_mask_destroy(void *ctx) {
    if (!ctx) return;
    HrReactiveMaskCtx *c = (HrReactiveMaskCtx *)ctx;
    if (c->pool && c->destroyPool) c->destroyPool(c->device, c->pool, NULL);
    if (c->pipeline && c->destroyPipeline) c->destroyPipeline(c->device, c->pipeline, NULL);
    if (c->pipelineLayout && c->destroyPipelineLayout) c->destroyPipelineLayout(c->device, c->pipelineLayout, NULL);
    if (c->setLayout && c->destroySetLayout) c->destroySetLayout(c->device, c->setLayout, NULL);
    if (c->sampler && c->destroySampler) c->destroySampler(c->device, c->sampler, NULL);
    free(c);
}

/* ---- Linearized HDR10 PQ / scRGB overlay composite & display encoder (embedded SPIR-V) ---- */
#define HR_HDR_SETS 32u

typedef struct HrHdrEncodePush {
    uint32_t width;
    uint32_t height;
    uint32_t encodeMode;
    uint32_t overlayMode;
    float paperWhiteNits;
    float peakNits;
    uint32_t tonemapMode;
    uint32_t debugMode;
} HrHdrEncodePush;

typedef struct HrHdrEncodeCtx {
    VkDevice device;
    VkSampler sampler;
    VkDescriptorSetLayout setLayout;
    VkPipelineLayout pipelineLayout;
    VkPipeline pipeline;
    VkDescriptorPool pool;
    VkDescriptorSet sets[HR_HDR_SETS];
    PFN_vkCreateSampler createSampler;
    PFN_vkDestroySampler destroySampler;
    PFN_vkCreateShaderModule createShaderModule;
    PFN_vkDestroyShaderModule destroyShaderModule;
    PFN_vkCreateDescriptorSetLayout createSetLayout;
    PFN_vkDestroyDescriptorSetLayout destroySetLayout;
    PFN_vkCreatePipelineLayout createPipelineLayout;
    PFN_vkDestroyPipelineLayout destroyPipelineLayout;
    PFN_vkCreateComputePipelines createComputePipelines;
    PFN_vkDestroyPipeline destroyPipeline;
    PFN_vkCreateDescriptorPool createPool;
    PFN_vkDestroyDescriptorPool destroyPool;
    PFN_vkAllocateDescriptorSets allocSets;
    PFN_vkUpdateDescriptorSets updateSets;
    PFN_vkCmdBindPipeline cmdBindPipeline;
    PFN_vkCmdBindDescriptorSets cmdBindSets;
    PFN_vkCmdPushConstants cmdPushConstants;
    PFN_vkCmdDispatch cmdDispatch;
    PFN_vkCmdPipelineBarrier cmdBarrier;
} HrHdrEncodeCtx;

HR_API void *hr_hdr_encode_create(void) {
    if (!g_device_loaded) return NULL;
    PFN_vkGetDeviceProcAddr gdpa = (PFN_vkGetDeviceProcAddr)(uintptr_t)g_device.getDeviceProcAddr;
    VkDevice dev = (VkDevice)(uintptr_t)g_device.device;
    HrHdrEncodeCtx *c = (HrHdrEncodeCtx *)calloc(1, sizeof(*c));
    if (!c) return NULL;
    c->device = dev;

    c->createSampler = (PFN_vkCreateSampler)gdpa(dev, "vkCreateSampler");
    c->destroySampler = (PFN_vkDestroySampler)gdpa(dev, "vkDestroySampler");
    c->createShaderModule = (PFN_vkCreateShaderModule)gdpa(dev, "vkCreateShaderModule");
    c->destroyShaderModule = (PFN_vkDestroyShaderModule)gdpa(dev, "vkDestroyShaderModule");
    c->createSetLayout = (PFN_vkCreateDescriptorSetLayout)gdpa(dev, "vkCreateDescriptorSetLayout");
    c->destroySetLayout = (PFN_vkDestroyDescriptorSetLayout)gdpa(dev, "vkDestroyDescriptorSetLayout");
    c->createPipelineLayout = (PFN_vkCreatePipelineLayout)gdpa(dev, "vkCreatePipelineLayout");
    c->destroyPipelineLayout = (PFN_vkDestroyPipelineLayout)gdpa(dev, "vkDestroyPipelineLayout");
    c->createComputePipelines = (PFN_vkCreateComputePipelines)gdpa(dev, "vkCreateComputePipelines");
    c->destroyPipeline = (PFN_vkDestroyPipeline)gdpa(dev, "vkDestroyPipeline");
    c->createPool = (PFN_vkCreateDescriptorPool)gdpa(dev, "vkCreateDescriptorPool");
    c->destroyPool = (PFN_vkDestroyDescriptorPool)gdpa(dev, "vkDestroyDescriptorPool");
    c->allocSets = (PFN_vkAllocateDescriptorSets)gdpa(dev, "vkAllocateDescriptorSets");
    c->updateSets = (PFN_vkUpdateDescriptorSets)gdpa(dev, "vkUpdateDescriptorSets");
    c->cmdBindPipeline = (PFN_vkCmdBindPipeline)gdpa(dev, "vkCmdBindPipeline");
    c->cmdBindSets = (PFN_vkCmdBindDescriptorSets)gdpa(dev, "vkCmdBindDescriptorSets");
    c->cmdPushConstants = (PFN_vkCmdPushConstants)gdpa(dev, "vkCmdPushConstants");
    c->cmdDispatch = (PFN_vkCmdDispatch)gdpa(dev, "vkCmdDispatch");
    c->cmdBarrier = (PFN_vkCmdPipelineBarrier)gdpa(dev, "vkCmdPipelineBarrier");

    if (!c->createSampler || !c->createShaderModule || !c->createSetLayout || !c->createPipelineLayout ||
        !c->createComputePipelines || !c->createPool || !c->allocSets || !c->updateSets ||
        !c->cmdBindPipeline || !c->cmdBindSets || !c->cmdPushConstants || !c->cmdDispatch || !c->cmdBarrier) {
        hr_log(2, "hr_hdr_encode_create failed: missing core Vulkan entry points");
        free(c);
        return NULL;
    }

    VkSamplerCreateInfo sampInfo;
    memset(&sampInfo, 0, sizeof(sampInfo));
    sampInfo.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
    sampInfo.magFilter = VK_FILTER_LINEAR;
    sampInfo.minFilter = VK_FILTER_LINEAR;
    sampInfo.addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sampInfo.addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sampInfo.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    if (c->createSampler(dev, &sampInfo, NULL, &c->sampler) != VK_SUCCESS) {
        hr_hdr_encode_destroy(c);
        return NULL;
    }

    VkDescriptorSetLayoutBinding bindings[3];
    memset(bindings, 0, sizeof(bindings));
    for (uint32_t i = 0; i < 2; i++) {
        bindings[i].binding = i;
        bindings[i].descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
        bindings[i].descriptorCount = 1u;
        bindings[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    }
    bindings[2].binding = 2;
    bindings[2].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
    bindings[2].descriptorCount = 1u;
    bindings[2].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;

    VkDescriptorSetLayoutCreateInfo dslInfo;
    memset(&dslInfo, 0, sizeof(dslInfo));
    dslInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    dslInfo.bindingCount = 3u;
    dslInfo.pBindings = bindings;
    if (c->createSetLayout(dev, &dslInfo, NULL, &c->setLayout) != VK_SUCCESS) {
        hr_hdr_encode_destroy(c);
        return NULL;
    }

    VkPushConstantRange pcRange;
    pcRange.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    pcRange.offset = 0u;
    pcRange.size = sizeof(HrHdrEncodePush);

    VkPipelineLayoutCreateInfo plInfo;
    memset(&plInfo, 0, sizeof(plInfo));
    plInfo.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    plInfo.setLayoutCount = 1u;
    plInfo.pSetLayouts = &c->setLayout;
    plInfo.pushConstantRangeCount = 1u;
    plInfo.pPushConstantRanges = &pcRange;
    if (c->createPipelineLayout(dev, &plInfo, NULL, &c->pipelineLayout) != VK_SUCCESS) {
        hr_hdr_encode_destroy(c);
        return NULL;
    }

    VkShaderModuleCreateInfo smInfo;
    memset(&smInfo, 0, sizeof(smInfo));
    smInfo.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    smInfo.codeSize = sizeof(kHdrEncodeSpv);
    smInfo.pCode = kHdrEncodeSpv;
    VkShaderModule module = VK_NULL_HANDLE;
    if (c->createShaderModule(dev, &smInfo, NULL, &module) != VK_SUCCESS) {
        hr_hdr_encode_destroy(c);
        return NULL;
    }

    VkComputePipelineCreateInfo cpInfo;
    memset(&cpInfo, 0, sizeof(cpInfo));
    cpInfo.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
    cpInfo.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    cpInfo.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
    cpInfo.stage.module = module;
    cpInfo.stage.pName = "main";
    cpInfo.layout = c->pipelineLayout;
    VkResult pr = c->createComputePipelines(dev, VK_NULL_HANDLE, 1u, &cpInfo, NULL, &c->pipeline);
    c->destroyShaderModule(dev, module, NULL);
    if (pr != VK_SUCCESS) {
        hr_hdr_encode_destroy(c);
        return NULL;
    }

    VkDescriptorPoolSize poolSizes[2];
    poolSizes[0].type = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    poolSizes[0].descriptorCount = 2u * HR_HDR_SETS;
    poolSizes[1].type = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
    poolSizes[1].descriptorCount = 1u * HR_HDR_SETS;
    VkDescriptorPoolCreateInfo poolInfo;
    memset(&poolInfo, 0, sizeof(poolInfo));
    poolInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    poolInfo.maxSets = HR_HDR_SETS;
    poolInfo.poolSizeCount = 2u;
    poolInfo.pPoolSizes = poolSizes;
    if (c->createPool(dev, &poolInfo, NULL, &c->pool) != VK_SUCCESS) {
        hr_hdr_encode_destroy(c);
        return NULL;
    }

    VkDescriptorSetLayout layouts[HR_HDR_SETS];
    for (uint32_t i = 0; i < HR_HDR_SETS; i++) layouts[i] = c->setLayout;
    VkDescriptorSetAllocateInfo allocInfo;
    memset(&allocInfo, 0, sizeof(allocInfo));
    allocInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    allocInfo.descriptorPool = c->pool;
    allocInfo.descriptorSetCount = HR_HDR_SETS;
    allocInfo.pSetLayouts = layouts;
    if (c->allocSets(dev, &allocInfo, c->sets) != VK_SUCCESS) {
        hr_hdr_encode_destroy(c);
        return NULL;
    }

    return c;
}

HR_API int32_t hr_hdr_encode_dispatch(void *ctx, const HrHdrEncodeDispatchInfo *desc) {
    if (!ctx || !desc || !desc->commandBuffer || desc->width == 0 || desc->height == 0 ||
        !desc->scene.view || !desc->output.view) {
        hr_log(2, "hr_hdr_encode_dispatch failed: invalid arguments or null image view");
        return -1;
    }

    HrHdrEncodeCtx *c = (HrHdrEncodeCtx *)ctx;
    VkCommandBuffer cmd = (VkCommandBuffer)(uintptr_t)desc->commandBuffer;
    VkDescriptorSet set = c->sets[desc->frameSlot % HR_HDR_SETS];

    uint64_t overlayView = desc->overlay.view ? desc->overlay.view : desc->scene.view;
    uint32_t overlayMode = desc->overlay.view ? desc->overlayMode : 0u;

    VkDescriptorImageInfo imgs[3];
    memset(imgs, 0, sizeof(imgs));
    imgs[0].sampler = c->sampler;
    imgs[0].imageView = (VkImageView)(uintptr_t)desc->scene.view;
    imgs[0].imageLayout = VK_IMAGE_LAYOUT_GENERAL;
    imgs[1].sampler = c->sampler;
    imgs[1].imageView = (VkImageView)(uintptr_t)overlayView;
    imgs[1].imageLayout = VK_IMAGE_LAYOUT_GENERAL;
    imgs[2].imageView = (VkImageView)(uintptr_t)desc->output.view;
    imgs[2].imageLayout = VK_IMAGE_LAYOUT_GENERAL;

    VkWriteDescriptorSet writes[3];
    memset(writes, 0, sizeof(writes));
    for (uint32_t i = 0; i < 3; i++) {
        writes[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
        writes[i].dstSet = set;
        writes[i].dstBinding = i;
        writes[i].descriptorCount = 1u;
        writes[i].descriptorType = i < 2 ? VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER : VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
        writes[i].pImageInfo = &imgs[i];
    }
    c->updateSets(c->device, 3u, writes, 0u, NULL);

    HrHdrEncodePush push;
    push.width = desc->width;
    push.height = desc->height;
    push.encodeMode = desc->encodeMode;
    push.overlayMode = overlayMode;
    push.paperWhiteNits = (isfinite(desc->paperWhiteNits) && desc->paperWhiteNits >= 80.0f) ? fminf(desc->paperWhiteNits, 400.0f) : 203.0f;
    push.peakNits = (isfinite(desc->peakNits) && desc->peakNits >= 400.0f) ? fminf(desc->peakNits, 4000.0f) : 1000.0f;
    push.tonemapMode = desc->tonemapMode;
    push.debugMode = desc->debugMode;

    c->cmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, c->pipeline);
    c->cmdBindSets(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, c->pipelineLayout, 0u, 1u, &set, 0u, NULL);
    c->cmdPushConstants(cmd, c->pipelineLayout, VK_SHADER_STAGE_COMPUTE_BIT, 0u, sizeof(push), &push);
    c->cmdDispatch(cmd, (desc->width + 7u) / 8u, (desc->height + 7u) / 8u, 1u);

    VkImageMemoryBarrier barrier;
    memset(&barrier, 0, sizeof(barrier));
    barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    barrier.srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_SHADER_READ_BIT;
    barrier.oldLayout = VK_IMAGE_LAYOUT_GENERAL;
    barrier.newLayout = VK_IMAGE_LAYOUT_GENERAL;
    barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    barrier.image = (VkImage)(uintptr_t)desc->output.handle;
    barrier.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
    barrier.subresourceRange.levelCount = 1u;
    barrier.subresourceRange.layerCount = 1u;
    c->cmdBarrier(cmd, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                  VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                  0u, 0u, NULL, 0u, NULL, 1u, &barrier);
    return 0;
}

HR_API void hr_hdr_encode_destroy(void *ctx) {
    if (!ctx) return;
    HrHdrEncodeCtx *c = (HrHdrEncodeCtx *)ctx;
    if (c->pool && c->destroyPool) c->destroyPool(c->device, c->pool, NULL);
    if (c->pipeline && c->destroyPipeline) c->destroyPipeline(c->device, c->pipeline, NULL);
    if (c->pipelineLayout && c->destroyPipelineLayout) c->destroyPipelineLayout(c->device, c->pipelineLayout, NULL);
    if (c->setLayout && c->destroySetLayout) c->destroySetLayout(c->device, c->setLayout, NULL);
    if (c->sampler && c->destroySampler) c->destroySampler(c->device, c->sampler, NULL);
    free(c);
}

/* Thin wrapper to retain UsVkFrameGenBackend so we can remap transferFunction for FSR3
 * (upstream usvk_framegen.cpp casts UsVkFrameGenTransferFunction directly to
 * FfxApiBackbufferTransferFunction: SRGB=0, PQ=1, SCRGB=2 instead of SRGB=0, GAMMA22=1, PQ=2, SCRGB=3). */
typedef struct HrFrameGenCtx {
    UsVkFrameGenContext *ctx;
    UsVkFrameGenBackend backend;
} HrFrameGenCtx;

static UsVkFrameGenTransferFunction map_fg_transfer_for_backend(UsVkFrameGenBackend backend, int32_t tf) {
    if (backend == USVK_FRAMEGEN_BACKEND_FSR3) {
        if (tf == USVK_FRAMEGEN_TRANSFER_PQ) return (UsVkFrameGenTransferFunction)1;    /* FFX_API_BACKBUFFER_TRANSFER_FUNCTION_PQ */
        if (tf == USVK_FRAMEGEN_TRANSFER_SCRGB) return (UsVkFrameGenTransferFunction)2; /* FFX_API_BACKBUFFER_TRANSFER_FUNCTION_SCRGB */
    }
    return (UsVkFrameGenTransferFunction)tf;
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
    ci.assetLoader = hr_asset_loader();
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
    HrFrameGenCtx *wrap = (HrFrameGenCtx *)calloc(1, sizeof(*wrap));
    if (!wrap) {
        usvkFrameGenDestroy(ctx);
        return NULL;
    }
    wrap->ctx = ctx;
    wrap->backend = backend;
    return wrap;
}

HR_API int32_t hr_framegen_prepare(void *ctx, const HrFrameGenPrepareInfo *desc) {
    if (!ctx || !desc || !desc->commandBuffer || desc->frameIndex == 0) {
        hr_log(2, "hr_framegen_prepare failed: code=-1 (null ctx/desc/commandBuffer or frameIndex==0)");
        return -1;
    }
    HrFrameGenCtx *wrap = (HrFrameGenCtx *)ctx;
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
    pd.transferFunction = map_fg_transfer_for_backend(wrap->backend, desc->transferFunction);
    pd.minLuminance = desc->minLuminance;
    pd.maxLuminance = desc->maxLuminance;
    pd.reset = desc->reset != 0;
    pd.color = to_usvk_fg_image(&desc->color);
    pd.depth = to_usvk_fg_image(&desc->depth);
    pd.motionVectors = to_usvk_fg_image(&desc->motionVectors);
    UsVkResult res = usvkFrameGenPrepare(wrap->ctx, &pd);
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
    HrFrameGenCtx *wrap = (HrFrameGenCtx *)ctx;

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
    dd.transferFunction = map_fg_transfer_for_backend(wrap->backend, desc->transferFunction);
    dd.minLuminance = desc->minLuminance;
    dd.maxLuminance = desc->maxLuminance;
    dd.reset = desc->reset != 0;
    dd.interpolationPhase = desc->interpolationPhase;
    dd.color = to_usvk_fg_image(&desc->color);
    dd.output = to_usvk_fg_image(&desc->output);
    UsVkResult res = usvkFrameGenDispatch(wrap->ctx, &dd);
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
    HrFrameGenCtx *wrap = (HrFrameGenCtx *)ctx;
    return (int32_t)usvkFrameGenRetireFrame(wrap->ctx, completedFrameIndex);
}

HR_API void hr_framegen_destroy(void *ctx) {
    if (!ctx) return;
    HrFrameGenCtx *wrap = (HrFrameGenCtx *)ctx;
    if (wrap->ctx) usvkFrameGenDestroy(wrap->ctx);
    free(wrap);
}
