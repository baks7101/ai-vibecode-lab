# syntax=docker/dockerfile:1.10
# ---------------------------------------------------------------------
# MediTriage LLM-Guard image: everything built in, nothing fetched later
# ---------------------------------------------------------------------
# The upstream laiyer/llm-guard-api image fetches things AT RUNTIME
# (found 28-29 Nov while testing it as UID 10001, read-only):
#   - ML models from HuggingFace, and calls the HuggingFace API to list
#     files on every load when given a repo name (optimum)
#   - an unused Chinese spaCy package (pip install inside the container)
#   - the Public Suffix List (tldextract, used by Presidio's email check),
#     which also CRASHES on a read-only filesystem (lock file)
# Upstream is also NOT MAINTAINED: :latest is the same digest as our pin
# (llm-guard 0.3.16, Debian 12.10). CI's first real image scan (30 Nov)
# found 992 HIGH/CRITICAL, so we harden on top of it here. Longer term
# (logged): build from a maintained python base + pip install llm-guard.
#
# Steps:
#   1. Pinned upstream base (digest).
#   2. Fetch ONLY the onnx/ model files at LLM-Guard's pinned commits into
#      fixed folders; print SHA-256 for the AI-BOM. First, because models
#      rarely change: later edits reuse this cached 1.5 GB layer.
#   3. OS hardening: Debian security updates; remove the C/C++ toolchain
#      (linux-libc-dev and its dependants; ~850 kernel-header CVEs that a
#      container cannot exploit, and no compiler for an attacker).
#   4. Python hardening: remove unused packages, upgrade within major
#      versions, then pip check (fails on any broken requirement).
#   5. Patches (fail the build if upstream code changes):
#      5a. Sensitive scanner English only.
#      5b. Email check uses tldextract's bundled list.
#   6. Install the cluster ConfigMap as the image default config.
#   7. Offline mode.
#   8. Offline self-test through the SERVER'S OWN code path, network OFF.
#   9. Fail the build if any Chinese spaCy package got installed.
#
# Build (from the repo root):
#   docker build --build-context k8s=k8s -t <name> llm-guard/
#
# Runtime needs: UID 10001, read-only root filesystem, and ONE writable
# path: /tmp (in-memory, size-capped). Proven 29 Nov: torch/dill need a
# temp directory at import and crash without one.
# ---------------------------------------------------------------------
FROM laiyer/llm-guard-api@sha256:bea3efb1220ad18149b73de625c55e6d835bf8b45023a089a3762012a86550ba

# 2. Fetch only the onnx/ model files, at LLM-Guard's own pinned commits.
RUN --mount=type=bind,source=build_check.py,target=/tmp/build/build_check.py \
    python3 /tmp/build/build_check.py fetch

# 3. OS hardening (needs root; switch straight back afterwards).
#    Trade-off: apt-get upgrade installs whatever Debian has published on
#    build day, so builds can differ over time. Accepted: that is how
#    security fixes arrive, and every build is scanned and digest-pinned.
USER root
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get -y upgrade \
 && apt-get -y purge --auto-remove build-essential g++ g++-12 libstdc++-12-dev libc6-dev linux-libc-dev \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*
USER user

# 4. Python hardening (CI image scan 30 Nov: 81 Python findings).
#    Removed if nothing requires them (checked, not assumed): datasets
#    (and with it pyarrow), aiohttp.
#    Upgraded, then pip check fails the build on any broken requirement
#    (it caught a fastapi upgrade breaking upstream's exact pins).
#    setuptools is upgraded for the wheel and jaraco.context copies it
#    bundles in setuptools/_vendor.
#    Not upgraded on purpose (reviewed exceptions in llm-guard/.trivyignore):
#    - starlette: llm-guard-api pins fastapi==0.115.12, which needs
#      starlette <0.47; the fix is in 0.49.1.
#    - transformers (4 -> 5 is a breaking major) and torch (required by
#      llm-guard and optimum).
#    - cryptography: presidio-anonymizer requires <44.1; fixes from 46.
#    - json_repair: llm-guard pins ==0.44.1.
RUN set -e; \
    for pkg in datasets pyarrow aiohttp; do \
      req=$(python3 -m pip show "$pkg" 2>/dev/null | sed -n 's/^Required-by: //p'); \
      if python3 -m pip show "$pkg" >/dev/null 2>&1 && [ -z "$req" ]; then \
        echo "Removing $pkg (nothing requires it)"; python3 -m pip uninstall -y "$pkg"; \
      else echo "Keeping $pkg (required by: ${req:-not installed})"; fi; \
    done; \
    python3 -m pip install --no-cache-dir --upgrade \
      "urllib3>=2.6.3,<3" \
      "nltk>=3.10.4,<4" \
      "protobuf>=5.29.6,<6" \
      "onnx>=1.21.0,<2" \
      "anyio>=4.14.2,<5" \
      "certifi>=2026.10.18" \
      "fsspec>=2026.6.0" \
      "setuptools"; \
    python3 -m pip check; \
    python3 -m pip list 2>/dev/null | grep -i -E "^(urllib3|nltk|protobuf|cryptography|onnx|anyio|certifi|json.repair|fsspec|setuptools|datasets|pyarrow) "

# 5a. English-only Sensitive scanner. Must match exactly once.
RUN python3 - <<'PY'
import pathlib, sys
import llm_guard.output_scanners.sensitive as sensitive

path = pathlib.Path(sensitive.__file__)
old = "get_regex_patterns(regex_patterns), [], ALL_SUPPORTED_LANGUAGES"
new = 'get_regex_patterns(regex_patterns), [], ["en"]'
text = path.read_text()
count = text.count(old)
if count != 1:
    sys.exit(f"PATCH FAILED: expected 1 match in {path}, found {count}. "
             "Upstream code changed: review before building.")
path.write_text(text.replace(old, new, 1))
print(f"Patched {path}: Sensitive scanner now loads English only")
PY

# 5b. Offline email check. Upstream calls tldextract.extract(), which
#     downloads the Public Suffix List and needs a writable cache (it
#     crashes on a read-only filesystem). suffix_list_urls=() means use the
#     list bundled with the library; cache_dir=None means no disk cache.
#     Trade-off: the list is as current as the tldextract version.
RUN python3 - <<'PY'
import pathlib, sys
import presidio_analyzer.predefined_recognizers.email_recognizer as email_rec

path = pathlib.Path(email_rec.__file__)
text = path.read_text()
patches = [
    ("import tldextract\n",
     "import tldextract\n"
     "_OFFLINE_TLD_EXTRACT = tldextract.TLDExtract(suffix_list_urls=(), cache_dir=None)\n"),
    ("tldextract.extract(pattern_text)",
     "_OFFLINE_TLD_EXTRACT(pattern_text)"),
]
for old, new in patches:
    count = text.count(old)
    if count != 1:
        sys.exit(f"PATCH FAILED: expected 1 match of {old!r} in {path}, found {count}. "
                 "Upstream code changed: review before building.")
    text = text.replace(old, new, 1)
path.write_text(text)
print(f"Patched {path}: email check now uses the bundled suffix list, no network, no disk cache")
PY

# 6. Install the cluster ConfigMap as the image default config.
RUN --mount=type=bind,source=build_check.py,target=/tmp/build/build_check.py \
    --mount=type=bind,from=k8s,source=20-configmap.yaml,target=/tmp/build/20-configmap.yaml \
    python3 /tmp/build/build_check.py config

# 7. Offline mode: HuggingFace libraries refuse to download anything.
ENV HF_HUB_OFFLINE=1 \
    TRANSFORMERS_OFFLINE=1

# 8. Offline self-test through the server's own code path, NO network.
RUN --network=none \
    --mount=type=bind,source=build_check.py,target=/tmp/build/build_check.py \
    --mount=type=bind,from=k8s,source=20-configmap.yaml,target=/tmp/build/20-configmap.yaml \
    python3 /tmp/build/build_check.py selftest

# 9. The English-only patch must have prevented the Chinese install.
RUN if python3 -m pip list 2>/dev/null | grep -qi -E "zh[-_]core[-_]web|pkuseg"; then \
      echo "BUILD FAILED: a Chinese spaCy package is installed; the English-only patch did not take effect" >&2; \
      exit 1; \
    fi; \
    echo "No Chinese spaCy packages installed"

# ENTRYPOINT is inherited unchanged from the base image; USER is 'user'.
