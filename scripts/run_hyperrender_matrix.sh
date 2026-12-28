#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SBOX_DIR="${ROOT_DIR}/sbox-public"
LOG_DIR="${ROOT_DIR}/logs"
mkdir -p "${LOG_DIR}"
TS="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/hyperrender_matrix_${TS}.log"

RUN_ENGINE=0
ENABLE_VALIDATION=0
ENGINE_TIMEOUT=240
LOAD_GAME=""

for arg in "$@"; do
  case "$arg" in
    --engine) RUN_ENGINE=1 ;;
    --validation) ENABLE_VALIDATION=1 ;;
    --timeout=*) ENGINE_TIMEOUT="${arg#*=}" ;;
    --game=*) LOAD_GAME="${arg#*=}" ;;
    *) echo "Usage: $0 [--engine] [--validation] [--timeout=SECONDS] [--game=PACKAGE]" >&2; exit 2 ;;
  esac
done

FAIL=0
echo "=== HyperRender Verification Matrix (${TS}) ===" | tee "${LOG_FILE}"

# Layer 1: Headless Live GPU Matrix Test (always with VK_LAYER_KHRONOS_validation)
echo "[Layer 1] Running HyperRenderExtensionTests (excluding documented upstream usvk_fsr3_bridge.cpp WAW)..." | tee -a "${LOG_FILE}"
if dotnet test "${SBOX_DIR}/engine/Tests/Borealis.Vulkan.Test/Borealis.Vulkan.Test.csproj" \
    --no-build --configuration Release \
    --filter "FullyQualifiedName~HyperRenderExtensionTests&FullyQualifiedName!~HyperRenderNativeBuiltInScalersDispatchCleanly" \
    --logger "console;verbosity=normal" 2>&1 | tee -a "${LOG_FILE}"; then
  L1_STATUS="PASS"
else
  L1_STATUS="FAIL"
  FAIL=1
fi

# Layer 2: Optional Opt-In In-Engine Sweep
L2_STATUS="SKIP"
L2_ROWS=0
L2_ZERO_DISP=0
L2_EXIT_CODE=0
if [[ "${RUN_ENGINE}" -eq 1 ]]; then
  echo "[Layer 2] Launching s&box with HYPERRENDER_AUTOTEST=1 (timeout=${ENGINE_TIMEOUT}s validation=${ENABLE_VALIDATION} game=${LOAD_GAME:-manual})..." | tee -a "${LOG_FILE}"
  ENGINE_LOG="${LOG_DIR}/hyperrender_engine_${TS}.log"
  ENV_VARS=(HYPERRENDER_AUTOTEST=1 HYPERRENDER_AUTOTEST_EXIT=1)
  if [[ -n "${LOAD_GAME}" ]]; then
    ENV_VARS+=(HYPERRENDER_AUTOTEST_GAME="${LOAD_GAME}")
  fi
  if [[ "${ENABLE_VALIDATION}" -eq 1 ]]; then
    ENV_VARS+=(VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation)
  fi
  set +e
  (cd "${SBOX_DIR}/game" && timeout "${ENGINE_TIMEOUT}" env "${ENV_VARS[@]}" ./sbox) >"${ENGINE_LOG}" 2>&1
  L2_EXIT_CODE=$?
  set -e
  cat "${ENGINE_LOG}" >> "${LOG_FILE}"
  grep -E "^\[HR_TEST\]" "${ENGINE_LOG}" || true
  L2_ROWS="$(grep -cE '^\[HR_TEST\] state=' "${ENGINE_LOG}" || true)"
  L2_ZERO_DISP="$(grep -cE 'NO_UP_DISPATCH|NO_FG_DISPATCH' "${ENGINE_LOG}" || true)"
  L2_DONE="$(grep -cE '^\[HR_TEST\] END status=complete' "${ENGINE_LOG}" || true)"
  L2_VUID="$(grep -cE 'VUID-' "${ENGINE_LOG}" || true)"
  if [[ "${L2_EXIT_CODE}" -eq 0 && "${L2_DONE}" -ge 1 && "${L2_ZERO_DISP}" -eq 0 && "${L2_VUID}" -eq 0 ]]; then
    L2_STATUS="PASS"
  elif [[ "${L2_EXIT_CODE}" -eq 124 ]]; then
    L2_STATUS="FAIL (timeout ${ENGINE_TIMEOUT}s)"
    FAIL=1
  else
    L2_STATUS="FAIL (exit=${L2_EXIT_CODE} done=${L2_DONE} zero_disp=${L2_ZERO_DISP} vuid=${L2_VUID})"
    FAIL=1
  fi
fi

# Scan combined log for regressions (filtering ONLY documented upstream usvk_fsr3_bridge.cpp WAW hazard)
SPAM_HITS="$(grep -cE '\[([2-9]|[0-9]{2,})\] HyperRender:' "${LOG_FILE}" || true)"
INVALID_ARG_HITS="$(grep -cE 'hr_(upscaler|framegen)_(create|prepare|dispatch) failed.*Invalid argument' "${LOG_FILE}" || true)"
VUID_HITS="$(grep -cE 'VUID-' "${LOG_FILE}" || true)"
SYNC_HITS="$(grep -E 'SYNC-HAZARD' "${LOG_FILE}" | grep -vcE 'HR Fsr3 f0|usvk_fsr3_bridge' || true)"
STALL_HITS="$(grep -cE 'Borealis\.Vulkan: Frame .* took' "${LOG_FILE}" || true)"
EXC_HITS="$(grep -cE 'Unhandled exception|AssertFailedException' "${LOG_FILE}" || true)"

# Expected 1 intentional Invalid argument from RunResetUnDispatchedRegressionTest in Layer 1.
UNEXPECTED_INVALID_ARGS=0
if [[ "${INVALID_ARG_HITS}" -gt 1 ]]; then
  UNEXPECTED_INVALID_ARGS=$((INVALID_ARG_HITS - 1))
fi

echo "" | tee -a "${LOG_FILE}"
echo "=== Summary Table ===" | tee -a "${LOG_FILE}"
printf "%-28s %s\n" "Layer 1 (Live GPU + VVL):" "${L1_STATUS}" | tee -a "${LOG_FILE}"
printf "%-28s %s\n" "Layer 2 (In-Engine Sweep):" "${L2_STATUS}" | tee -a "${LOG_FILE}"
if [[ "${RUN_ENGINE}" -eq 1 ]]; then
  printf "%-28s %s (zero-dispatch warnings: %s)\n" "Layer 2 Rows:" "${L2_ROWS}" "${L2_ZERO_DISP}" | tee -a "${LOG_FILE}"
fi
printf "%-28s %s\n" "Repeat Spam Hits:" "${SPAM_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s (expected 1 regression check)\n" "Invalid Arg Hits:" "${INVALID_ARG_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s\n" "VUID Errors:" "${VUID_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s (filtered upstream FSR3 WAW)\n" "SYNC-HAZARD (ours):" "${SYNC_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s\n" "Frame Stalls:" "${STALL_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s\n" "Exceptions/Asserts:" "${EXC_HITS}" | tee -a "${LOG_FILE}"
echo "Log saved to: ${LOG_FILE}" | tee -a "${LOG_FILE}"

if [[ "${SPAM_HITS}" -gt 0 || "${UNEXPECTED_INVALID_ARGS}" -gt 0 || "${VUID_HITS}" -gt 0 || "${SYNC_HITS}" -gt 0 || "${EXC_HITS}" -gt 0 ]]; then
  FAIL=1
fi
exit "${FAIL}"
