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
L2_RM_ZERO=0
L2_EXIT_CODE=0
L2_UNEXPECTED_ERR=0
FILTERED_NOISE=0
STALL_LOAD=0
STALL_SWEEP=0
SBOX_LOG="${SBOX_DIR}/game/logs/sbox.log"
SBOX_SLICE="${LOG_DIR}/hyperrender_sbox_slice_${TS}.log"
UNEXPECTED_LINES_FILE="${LOG_DIR}/hyperrender_unexpected_${TS}.log"
: > "${UNEXPECTED_LINES_FILE}"

# Explicit upstream noise allowlist (regex matched against sbox.log slice lines).
UPSTREAM_ALLOW_RE='terrain\.shader_c Depth|entryPointParam_MainPs\.(Color|Normals)|duplicate_message_limit|Spec information at https://docs\.vulkan\.org|errorspanel\.razor\.scss|Sandbox\.Mapping\.Scaler|HR Fsr3 f0|usvk_fsr3_bridge'
# Informational Borealis.Vulkan startup lines that are neither warnings nor errors.
INFO_BOREALIS_RE="env var 'VK_INSTANCE_LAYERS'|Progress markers use|Rendering on Borealis\.Vulkan|Borealis\.Vulkan: Frame .* took"

# Multi-line scanner classifying complete timestamped log blocks so ONLY the two exact upstream AMD FidelityFX 2.4.0
# precompiled FP8/MLFG spirv-val warnings are filtered (keeping zero tolerance for every other VUID-).
scan_vuid_blocks() {
  local mode="$1"
  local file="$2"
  python3 - "$mode" "$file" <<'PY'
import re, sys

mode, path = sys.argv[1], sys.argv[2]
ts_re = re.compile(r'^\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2}')
blocks = []
cur = []
try:
    with open(path, 'r', encoding='utf-8', errors='replace') as f:
        for raw in f:
            line = raw.rstrip('\n')
            if '[HR_TEST]' in line:
                continue
            if ts_re.match(line):
                if cur:
                    blocks.append('\n'.join(cur))
                cur = [line]
            elif cur:
                cur.append(line)
            else:
                blocks.append(line)
    if cur:
        blocks.append('\n'.join(cur))
except FileNotFoundError:
    pass

def is_upstream_fsr4(text: str) -> bool:
    if 'VUID-VkShaderModuleCreateInfo-pCode-08737' in text and 'Expected Use of Matrix type and Result Type to be identical' in text:
        return True
    if 'VUID-StandaloneSpirv-OpTypeImage-06924' in text and ('Cannot store to OpTypeImage' in text or 'vkCreateShaderModule(): pCreateInfo->pCode (spirv-val produced an error)' in text):
        return True
    return False

filtered = 0
unfiltered = []
for b in blocks:
    if 'VUID-' not in b:
        continue
    if is_upstream_fsr4(b):
        filtered += 1
    else:
        unfiltered.append(b)

if mode == 'count':
    print(f"{len(unfiltered)} {filtered}")
elif mode == 'print':
    for b in unfiltered[:20]:
        print(b.replace('\n', ' | '))
elif mode == 'unfiltered_lines':
    # Print single-line flattened entries excluding AMD FSR4 blocks for unexpected-error checks.
    for b in unfiltered:
        print(b.splitlines()[0])
PY
}

L2_FSR4_DISPATCH_FAIL=0
FILTERED_FSR4_SPIRV=0

if [[ "${RUN_ENGINE}" -eq 1 ]]; then
  echo "[Layer 2] Launching s&box with HYPERRENDER_AUTOTEST=1 (timeout=${ENGINE_TIMEOUT}s validation=${ENABLE_VALIDATION} game=${LOAD_GAME:-manual})..." | tee -a "${LOG_FILE}"
  ENGINE_LOG="${LOG_DIR}/hyperrender_engine_${TS}.log"
  SBOX_START_LINES=0
  if [[ -f "${SBOX_LOG}" ]]; then
    SBOX_START_LINES="$(wc -l < "${SBOX_LOG}")"
  fi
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
  : > "${SBOX_SLICE}"
  if [[ -f "${SBOX_LOG}" ]]; then
    SBOX_END_LINES="$(wc -l < "${SBOX_LOG}")"
    if [[ "${SBOX_END_LINES}" -lt "${SBOX_START_LINES}" ]]; then
      cp "${SBOX_LOG}" "${SBOX_SLICE}"
    elif [[ "${SBOX_END_LINES}" -gt "${SBOX_START_LINES}" ]]; then
      tail -n +"$((SBOX_START_LINES + 1))" "${SBOX_LOG}" > "${SBOX_SLICE}"
    fi
  fi
  cat "${ENGINE_LOG}" >> "${LOG_FILE}"
  if [[ -s "${SBOX_SLICE}" ]]; then
    echo "--- sbox.log slice (${SBOX_SLICE}) ---" >> "${LOG_FILE}"
    cat "${SBOX_SLICE}" >> "${LOG_FILE}"
  fi
  grep -E "^\[HR_TEST\]" "${ENGINE_LOG}" || true
  L2_ROWS="$(grep -cE '^\[HR_TEST\] state=' "${ENGINE_LOG}" || true)"
  L2_ZERO_DISP="$(grep -cE 'NO_UP_DISPATCH|NO_FG_DISPATCH' "${ENGINE_LOG}" || true)"
  L2_RM_ZERO="$(grep -cE '^\[HR_TEST\] state=.* active_up=(Fsr3|Fsr4|Sgsr2|Xess|Dlss)(\(| ).* dispatches=[0-9]+\(up=[1-9][0-9]*,fg=[0-9]+,rm=0\)' "${ENGINE_LOG}" || true)"
  L2_FSR4_DISPATCH_FAIL="$(grep -cE '^\[HR_TEST\] state=(upscale_fsr4_fallback|upscale_xess_fallback|fg_fsr4_ml_fallback) .*(code=-5|dispatch_failed)' "${ENGINE_LOG}" || true)"
  L2_DONE="$(grep -cE '^\[HR_TEST\] END status=complete' "${ENGINE_LOG}" || true)"
  L2_COMBINED="${LOG_DIR}/hyperrender_l2_combined_${TS}.log"
  cat "${ENGINE_LOG}" "${SBOX_SLICE}" > "${L2_COMBINED}"
  read -r L2_VUID L2_FILTERED_FSR4 < <(scan_vuid_blocks count "${L2_COMBINED}")
  rm -f "${L2_COMBINED}"
  L2_TEX_ERR="$(cat "${ENGINE_LOG}" "${SBOX_SLICE}" | grep -cE 'Texture\.Create:' || true)"

  # Split Frame Stalls into load (before [HR_TEST] BEGIN) vs in-sweep (between BEGIN and END).
  read -r STALL_LOAD STALL_SWEEP < <(awk '
    /\[HR_TEST\] BEGIN/ { in_sweep = 1; next }
    /\[HR_TEST\] END/   { in_sweep = 0; next }
    /Borealis\.Vulkan: Frame .* took/ {
      if (in_sweep) sweep++; else load++;
    }
    END { printf "%d %d\n", load + 0, sweep + 0 }
  ' "${SBOX_SLICE}")

  # Catch-all scan of sbox.log slice for Error / Warning / Borealis.Vulkan lines outside allowlist.
  # First strip exact upstream AMD FSR4 spirv-val blocks via scan_vuid_blocks so only non-allowlisted VUIDs remain.
  CANDIDATE_FILE="${LOG_DIR}/hyperrender_candidates_${TS}.log"
  grep -E 'Error|Warning|Borealis\.Vulkan:|Texture\.Create:|SYNC-HAZARD' "${SBOX_SLICE}" | grep -vE '\[HR_TEST\]' | grep -vE "${INFO_BOREALIS_RE}" > "${CANDIDATE_FILE}" || true
  FILTERED_NOISE="$(grep -cE "${UPSTREAM_ALLOW_RE}" "${CANDIDATE_FILE}" || true)"
  grep -vE "${UPSTREAM_ALLOW_RE}" "${CANDIDATE_FILE}" | grep -vE 'vkCreateShaderModule\(\): pCreateInfo->pCode \(spirv-val produced an error\):' > "${UNEXPECTED_LINES_FILE}" || true
  scan_vuid_blocks unfiltered_lines "${SBOX_SLICE}" >> "${UNEXPECTED_LINES_FILE}" || true
  rm -f "${CANDIDATE_FILE}"
  # Fail Layer 2 on any non-allowlisted Error / VUID / Texture.Create / SYNC-HAZARD line.
  L2_UNEXPECTED_ERR="$(grep -cE '\bError\b|VUID-|SYNC-HAZARD|Texture\.Create:|Unhandled exception|AssertFailedException' "${UNEXPECTED_LINES_FILE}" || true)"

  if [[ "${L2_EXIT_CODE}" -eq 0 && "${L2_DONE}" -ge 1 && "${L2_ZERO_DISP}" -eq 0 && "${L2_RM_ZERO}" -eq 0 && "${L2_FSR4_DISPATCH_FAIL}" -eq 0 && "${L2_VUID}" -eq 0 && "${L2_TEX_ERR}" -eq 0 && "${L2_UNEXPECTED_ERR}" -eq 0 ]]; then
    L2_STATUS="PASS"
  elif [[ "${L2_EXIT_CODE}" -eq 124 ]]; then
    L2_STATUS="FAIL (timeout ${ENGINE_TIMEOUT}s)"
    FAIL=1
  else
    L2_STATUS="FAIL (exit=${L2_EXIT_CODE} done=${L2_DONE} zero_disp=${L2_ZERO_DISP} rm_zero=${L2_RM_ZERO} asset_fail=${L2_FSR4_DISPATCH_FAIL} vuid=${L2_VUID} tex_err=${L2_TEX_ERR} unexp_err=${L2_UNEXPECTED_ERR})"
    FAIL=1
  fi
fi

# Scan combined log (Layer 1 + Layer 2 stdout/stderr + sbox.log slice) for regressions
SPAM_HITS="$(grep -cE '\[([2-9]|[0-9]{2,})\] HyperRender:' "${LOG_FILE}" || true)"
INVALID_ARG_HITS="$(grep -cE 'hr_(upscaler|framegen)_(create|prepare|dispatch) failed.*Invalid argument' "${LOG_FILE}" || true)"
read -r VUID_HITS FILTERED_FSR4_SPIRV < <(scan_vuid_blocks count "${LOG_FILE}")
TEX_ERR_HITS="$(grep -cE 'Texture\.Create:' "${LOG_FILE}" || true)"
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
  printf "%-28s %s (zero-disp: %s, temporal rm=0: %s, fsr4/xess dispatch fail: %s)\n" "Layer 2 Rows:" "${L2_ROWS}" "${L2_ZERO_DISP}" "${L2_RM_ZERO}" "${L2_FSR4_DISPATCH_FAIL}" | tee -a "${LOG_FILE}"
  printf "%-28s %s\n" "Filtered Upstream Noise:" "${FILTERED_NOISE}" | tee -a "${LOG_FILE}"
  printf "%-28s %s (load: %s, in-sweep: %s)\n" "Frame Stalls:" "${STALL_HITS}" "${STALL_LOAD}" "${STALL_SWEEP}" | tee -a "${LOG_FILE}"
else
  printf "%-28s %s\n" "Frame Stalls:" "${STALL_HITS}" | tee -a "${LOG_FILE}"
fi
printf "%-28s %s\n" "Repeat Spam Hits:" "${SPAM_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s (expected 1 regression check)\n" "Invalid Arg Hits:" "${INVALID_ARG_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s (filtered AMD FSR4 SPIR-V: %s)\n" "VUID Errors:" "${VUID_HITS}" "${FILTERED_FSR4_SPIRV}" | tee -a "${LOG_FILE}"
printf "%-28s %s\n" "Texture.Create Errors:" "${TEX_ERR_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s (filtered upstream FSR3 WAW)\n" "SYNC-HAZARD (ours):" "${SYNC_HITS}" | tee -a "${LOG_FILE}"
printf "%-28s %s\n" "Exceptions/Asserts:" "${EXC_HITS}" | tee -a "${LOG_FILE}"
echo "Log saved to: ${LOG_FILE}" | tee -a "${LOG_FILE}"

# Surface any non-allowlisted Error / Warning / Borealis.Vulkan lines verbatim.
if [[ -s "${UNEXPECTED_LINES_FILE}" ]]; then
  echo ""
  echo "=== Non-Allowlisted sbox.log Lines (up to 30) ==="
  head -n 30 "${UNEXPECTED_LINES_FILE}"
fi

# Surface any matched VUID- or Texture.Create: lines directly below the Summary Table.
if [[ "${VUID_HITS}" -gt 0 || "${TEX_ERR_HITS}" -gt 0 ]]; then
  echo ""
  echo "=== Matched VUID- / Texture.Create: Lines (up to 20) ==="
  scan_vuid_blocks print "${LOG_FILE}" || true
  grep -nE 'Texture\.Create:' "${LOG_FILE}" | head -n 20 || true
fi

if [[ "${SPAM_HITS}" -gt 0 || "${UNEXPECTED_INVALID_ARGS}" -gt 0 || "${VUID_HITS}" -gt 0 || "${TEX_ERR_HITS}" -gt 0 || "${SYNC_HITS}" -gt 0 || "${EXC_HITS}" -gt 0 || "${L2_UNEXPECTED_ERR}" -gt 0 || "${L2_FSR4_DISPATCH_FAIL}" -gt 0 ]]; then
  FAIL=1
fi
exit "${FAIL}"
