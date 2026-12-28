#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
DEPS_DIR="${ROOT_DIR}/deps"
RUN_BOOTSTRAP=false

for arg in "$@"; do
  case "$arg" in
    --bootstrap)
      RUN_BOOTSTRAP=true
      ;;
    -h|--help)
      echo "Usage: $0 [--bootstrap]"
      echo "  Clones sbox-public and all Vulkan graphics/latency SDK dependencies into:"
      echo "    ${ROOT_DIR}"
      echo "  --bootstrap  Run sbox-public/Setup.sh after cloning"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

clone_if_missing() {
  local url="$1"
  local dest="$2"
  if [[ -d "${dest}/.git" ]]; then
    echo "[skip] $(basename "${dest}") already cloned"
  elif [[ -e "${dest}" ]]; then
    echo "[warn] ${dest} exists and is not a git repo; skipping"
  else
    echo "[clone] ${url} -> ${dest}"
    git clone "${url}" "${dest}"
  fi
}

mkdir -p "${DEPS_DIR}"

# Core engine
clone_if_missing "https://github.com/Facepunch/sbox-public.git" "${ROOT_DIR}/sbox-public"

# Upscalers, frame generation & neural rendering
clone_if_missing "https://github.com/NVIDIAGameWorks/Streamline.git" "${DEPS_DIR}/Streamline"
clone_if_missing "https://github.com/NVIDIA-RTX/Streamline_Sample.git" "${DEPS_DIR}/Streamline_Sample"
clone_if_missing "https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK.git" "${DEPS_DIR}/FidelityFX-SDK"
clone_if_missing "https://github.com/intel/xess.git" "${DEPS_DIR}/xess"
clone_if_missing "https://github.com/apex-compute/ANR.git" "${DEPS_DIR}/ANR"
clone_if_missing "https://github.com/NVIDIAGameWorks/NVIDIAImageScaling.git" "${DEPS_DIR}/NVIDIAImageScaling"
clone_if_missing "https://github.com/quic/snapdragon-gsr.git" "${DEPS_DIR}/snapdragon-gsr"
clone_if_missing "https://github.com/NVIDIAGameWorks/RayTracingDenoiser.git" "${DEPS_DIR}/RayTracingDenoiser"

# Low-latency & frame pacing
clone_if_missing "https://github.com/GPUOpen-LibrariesAndSDKs/AntiLag2-SDK.git" "${DEPS_DIR}/AntiLag2-SDK"
clone_if_missing "https://github.com/ishitatsuyuki/LatencyFleX.git" "${DEPS_DIR}/LatencyFleX"
clone_if_missing "https://github.com/ishitatsuyuki/latencyflex2.git" "${DEPS_DIR}/latencyflex2"

# Prepare ANR binary drop-in directory
if [[ -d "${DEPS_DIR}/ANR" ]]; then
  mkdir -p "${DEPS_DIR}/ANR/bin"
fi

echo
echo "Manual step: extract the latest anr-fg-*-full.zip from"
echo "  https://github.com/apex-compute/ANR/releases"
echo "into ${DEPS_DIR}/ANR/bin/"

if [[ "${RUN_BOOTSTRAP}" == true ]]; then
  if [[ -x "${ROOT_DIR}/sbox-public/Setup.sh" || -f "${ROOT_DIR}/sbox-public/Setup.sh" ]]; then
    echo
    echo "[bootstrap] Running sbox-public/Setup.sh..."
    chmod +x "${ROOT_DIR}/sbox-public/Setup.sh"
    (cd "${ROOT_DIR}/sbox-public" && ./Setup.sh)
  else
    echo "[warn] sbox-public/Setup.sh not found; skipping bootstrap"
  fi
fi

echo
echo "Done."
