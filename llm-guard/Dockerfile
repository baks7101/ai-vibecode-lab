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
#
# This image does all of that at BUILD time, checks it, then locks it:
#   1.  Pinned upstream base (digest).
#   2.  Sensitive scanner patched to English only.
#   2b. Email check patched to use tldextract's bundled list.
#   3.  Fetch ONLY the onnx/ model files at LLM-Guard's pinned commits,
#       into fixed folders; print SHA-256 for the AI-BOM. (No unused
#       weights, no pickle files such as training_args.bin.)
#   3b. Install the cluster ConfigMap as the image default config, so the
#       guard runs the same scanners with or without the ConfigMap mount.
#   4.  Offline mode: nothing can be downloaded at runtime.
#   5.  Offline self-test through the SERVER'S OWN code path, network OFF.
#   6.  Fail the build if any Chinese spaCy package got installed.
# Models (3) come before config (3b) on purpose: models rarely change, so
# a config edit reuses the cached 1GB+ model layer.
#
# Build (from the repo root):
#   docker build --build-context k8s=k8s -t <name> llm-guard/
# --build-context k8s=k8s gives read access to k8s/ for the ConfigMap.
# Without it, "from=k8s" tries to pull an image called k8s and fails.
#
# Runtime needs: UID 10001, read-only root filesystem, and ONE writable
# path: /tmp (in-memory, size-capped). Proven 29 Nov: torch/dill need a
# temp directory at import and crash without one.
# ---------------------------------------------------------------------
FROM laiyer/llm-guard-api@sha256:bea3efb1220ad18149b73de625c55e6d835bf8b45023a089a3762012a86550ba

# 2. English-only Sensitive scanner. Must match exactly once or the build
#    fails, so an upstream change can never silently undo this patch.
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

# 2b. Offline email check. Upstream calls tldextract.extract(), which
#     downloads the Public Suffix List and needs a writable cache (it
#     crashes on a read-only filesystem). suffix_list_urls=() means use the
#     list bundled with the library; cache_dir=None means no disk cache.
#     Verified 29 Nov under UID 10001, read-only, no network.
#     Trade-off: the list is as current as the tldextract version, which is
#     refreshed whenever the image is rebuilt on a newer version.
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

# 3. Fetch only the onnx/ model files, at LLM-Guard's own pinned commits.
RUN --mount=type=bind,source=build_check.py,target=/tmp/build/build_check.py \
    python3 /tmp/build/build_check.py fetch

# 3b. Install the cluster ConfigMap as the image default config.
RUN --mount=type=bind,source=build_check.py,target=/tmp/build/build_check.py \
    --mount=type=bind,from=k8s,source=20-configmap.yaml,target=/tmp/build/20-configmap.yaml \
    python3 /tmp/build/build_check.py config

# 4. Offline mode: HuggingFace libraries refuse to download anything.
ENV HF_HUB_OFFLINE=1 \
    TRANSFORMERS_OFFLINE=1

# 5. Offline self-test through the server's own code path, NO network.
RUN --network=none \
    --mount=type=bind,source=build_check.py,target=/tmp/build/build_check.py \
    --mount=type=bind,from=k8s,source=20-configmap.yaml,target=/tmp/build/20-configmap.yaml \
    python3 /tmp/build/build_check.py selftest

# 6. The English-only patch must have prevented the Chinese install.
RUN if python3 -m pip list 2>/dev/null | grep -qi -E "zh[-_]core[-_]web|pkuseg"; then \
      echo "BUILD FAILED: a Chinese spaCy package is installed; the English-only patch did not take effect" >&2; \
      exit 1; \
    fi; \
    echo "No Chinese spaCy packages installed"

# USER and ENTRYPOINT are inherited unchanged from the base image.
