#!/usr/bin/env bash
# Backfill large blobs from the local bazel disk cache into the R2 bucket.
#
# Bazel uploads blobs itself through the Worker (tools/r2-cache/worker.js),
# but PUTs through a free-plan zone are capped at 100 MB, so oversized CAS
# blobs (big stage ODBs etc.) never make it. This script pushes them over the
# R2 S3 API (multipart, no size cap that matters) into the same key layout
# the Worker serves: cas/<sha256>, ac/<sha256>.
#
# Bazel's --disk_cache layout is identical (<dir>/{ac,cas}/<2hex>/<hash>),
# so after any local build of a big design, run this to publish its large
# artifacts. Objects already in the bucket are skipped.
#
# Usage: s3-backfill.sh [--all] [--min-size-mb N] [--ac-days N] [--dry-run] [--cache-dir DIR]
#   --jobs N     parallel uploads/checks in --all mode (default 8; ~80 MB each)
#   --all        sync EVERY missing CAS blob (any size) and then every missing AC
#                entry. Use with builds run at --remote_upload_local_results=false
#                (the k8s jobs and .bazelrc.user, since 2026-12-05): when an action
#                has an output over the Worker's 100 MB cap, a remote-uploading
#                bazel writes NO action-cache entry for it at all - not even to the
#                disk cache - so the big-blob mode below can never publish it and
#                every stage with a >100 MB ODB re-ran on the next host. With remote
#                uploads off, bazel writes complete AC entries to the disk cache and
#                this mode publishes them over S3 (no size cap).
#   --ac-days N  only consider disk-cache entries modified in the last N days,
#                in BOTH passes (0 = no bound; --days is an alias). Unbounded,
#                a long-lived host re-HEADs every big blob it ever built.
# Credentials: source ~/.hightide-r2-s3-env (AWS_ACCESS_KEY_ID,
# AWS_SECRET_ACCESS_KEY, R2_ENDPOINT), or have them in the environment.

set -euo pipefail

MIN_MB=95          # just under the 100 MB Worker cap
AC_DAYS=2          # AC pass looks at entries modified in the last N days
                   # (bounds the walk on hosts with months-old disk caches;
                   # pod emptyDir caches are always fully recent)
CACHE_DIR="${HOME}/.cache/bazel-disk-cache"
BUCKET=hightide-bazel-cache
DRY_RUN=0
ALL=0
JOBS=8             # --all parallelism; each aws CLI is ~80 MB, keep pods safe

while [[ $# -gt 0 ]]; do
  case "$1" in
    --min-size-mb) MIN_MB="$2"; shift 2 ;;
    --dry-run)     DRY_RUN=1; shift ;;
    --all)         ALL=1; shift ;;
    --jobs)        JOBS="$2"; shift 2 ;;
    --cache-dir)   CACHE_DIR="$2"; shift 2 ;;
    --ac-days|--days) AC_DAYS="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 1 ;;
  esac
done

if [[ -z "${R2_ENDPOINT:-}" && -r "${HOME}/.hightide-r2-s3-env" ]]; then
  # shellcheck source=/dev/null
  . "${HOME}/.hightide-r2-s3-env"
fi
: "${R2_ENDPOINT:?R2_ENDPOINT not set (source ~/.hightide-r2-s3-env)}"

# Script-scoped AWS config: 64 MB multipart chunks (a 2 GB blob is ~30 parts
# instead of ~230 at the 8 MB default — fewer chances for R2 to drop a part
# and fail CompleteMultipartUpload with InvalidPart).
_AWSCFG=$(mktemp)
printf '[default]\ns3 =\n  multipart_chunksize = 64MB\n' > "$_AWSCFG"
export AWS_CONFIG_FILE="$_AWSCFG"
# Hashes of every big blob that is in the bucket after pass 1 (uploaded now
# or already present): pass 2 publishes the AC entries that reference them.
_BIG=$(mktemp)
trap 'rm -f "$_AWSCFG" "$_BIG"' EXIT

MTIME=()
[[ "$AC_DAYS" -gt 0 ]] && MTIME=(-mtime -"$AC_DAYS")

if [[ $ALL -eq 1 ]]; then
  # CAS first, then AC, so a published AC never points at a missing blob.
  export BUCKET R2_ENDPOINT DRY_RUN AWS_CONFIG_FILE
  sync_one() {
    local f=$1 hash kind key size
    hash=$(basename "$f"); kind=$(basename "$(dirname "$(dirname "$f")")")
    [[ "$hash" =~ ^[0-9a-f]{64}$ ]] || return 0
    key="$kind/$hash"
    if [[ "${SKIP_HEAD:-0}" != 1 ]] && aws s3api head-object --bucket "$BUCKET" --key "$key" \
         --endpoint-url "$R2_ENDPOINT" >/dev/null 2>&1; then echo "S"; return 0; fi
    size=$(stat -c%s "$f" 2>/dev/null) || return 0
    if [[ $DRY_RUN -eq 1 ]]; then echo "U $size $key"; return 0; fi
    if aws s3 cp "$f" "s3://$BUCKET/$key" --endpoint-url "$R2_ENDPOINT" --no-progress >/dev/null 2>&1 \
       || aws s3 cp "$f" "s3://$BUCKET/$key" --endpoint-url "$R2_ENDPOINT" --no-progress >/dev/null 2>&1; then
      echo "U $size $key"
    else
      echo "F $key"
    fi
  }
  export -f sync_one
  _OUT=$(mktemp)
  # Incremental: only entries newer than the last successful --all run
  # (stamp kept in the cache dir), so the periodic pod pass and repeat local
  # runs don't re-HEAD tens of thousands of already-synced entries.
  STAMP="$CACHE_DIR/.s3-backfill-all.stamp"
  NEXT=$(mktemp "$CACHE_DIR/.s3-backfill-all.next.XXXX"); touch "$NEXT"
  SEL=("${MTIME[@]}"); [[ -f "$STAMP" ]] && SEL=(-newer "$STAMP")
  # A fresh pod's cache holds every blob it fetched (thousands), and one
  # HEAD per entry is an aws-cli process (~1.5 s): a 17k-entry pass took over
  # an hour at 8-way. Above LIST_MIN candidates, list the bucket once per
  # two-hex prefix (~400 keys, ~2.6 s each) and upload only what's missing.
  LIST_MIN=${LIST_MIN:-1500}
  export SKIP_HEAD=0
  for kind in cas ac; do
    [[ -d "$CACHE_DIR/$kind" ]] || continue
    _CAND=$(mktemp)
    find "$CACHE_DIR/$kind" -type f "${SEL[@]}" 2>/dev/null > "$_CAND"
    if [[ $(wc -l < "$_CAND") -ge $LIST_MIN ]]; then
      _HAVE=$(mktemp)
      awk -F/ '{print substr($NF,1,2)}' "$_CAND" | sort -u \
        | xargs -r -P "$JOBS" -I{} aws s3api list-objects-v2 --bucket "$BUCKET" \
            --prefix "$kind/{}" --endpoint-url "$R2_ENDPOINT" \
            --query 'Contents[].Key' --output text > "$_HAVE" \
        || { echo "listing $kind failed" >&2; echo "F list-$kind" >> "$_OUT"; }
      tr '\t' '\n' < "$_HAVE" | sed -n "s|^$kind/||p" | sort -u > "$_HAVE.s"
      n_have=$(awk -F/ '{print $NF}' "$_CAND" | sort | comm -12 - "$_HAVE.s" | wc -l)
      for ((i = 0; i < n_have; i++)); do echo S; done >> "$_OUT"
      awk -F/ '{print $NF"\t"$0}' "$_CAND" | sort -k1,1 \
        | join -t $'\t' -v 1 - "$_HAVE.s" | cut -f2 > "$_CAND.m"
      mv "$_CAND.m" "$_CAND"; rm -f "$_HAVE" "$_HAVE.s"
      SKIP_HEAD=1
    else
      SKIP_HEAD=0
    fi
    tr '\n' '\0' < "$_CAND" \
      | SKIP_HEAD=$SKIP_HEAD xargs -0 -r -P "$JOBS" -n 1 bash -c 'sync_one "$0"' >> "$_OUT"
    rm -f "$_CAND"
  done
  if grep -q "^F " "$_OUT" || [[ $DRY_RUN -eq 1 ]]; then rm -f "$NEXT"; else mv -f "$NEXT" "$STAMP"; fi
  awk '$1=="U"{u++; b+=$2; if($3 ~ /^ac\//) a++} $1=="S"{s++} $1=="F"{f++; print "upload FAILED: "$2 > "/dev/stderr"}
       END{printf "done (--all): %d uploaded (%d MB, %d AC), %d already present, %d failed\n", u, b/1048576, a, s, f}' "$_OUT"
  rm -f "$_OUT"
  exit 0
fi

uploaded=0 skipped=0 bytes=0 failed=0
for kind in cas ac; do
  [[ -d "$CACHE_DIR/$kind" ]] || continue
  while IFS= read -r f; do
    hash=$(basename "$f")
    [[ "$hash" =~ ^[0-9a-f]{64}$ ]] || continue
    key="$kind/$hash"
    if [[ "${SKIP_HEAD:-0}" != 1 ]] && aws s3api head-object --bucket "$BUCKET" --key "$key" \
         --endpoint-url "$R2_ENDPOINT" >/dev/null 2>&1; then
      skipped=$((skipped + 1))
      [[ $kind == cas ]] && echo "$hash" >> "$_BIG"
      continue
    fi
    # The disk-cache GC can delete a candidate between find and here.
    size=$(stat -c%s "$f" 2>/dev/null) || continue
    if [[ $DRY_RUN -eq 1 ]]; then
      echo "would upload $key ($((size / 1024 / 1024)) MB)"
    else
      echo "uploading $key ($((size / 1024 / 1024)) MB)"
      # Tolerate per-blob failures (transient R2 InvalidPart etc.): retry
      # once, then record and continue — never abort the remaining blobs.
      if ! aws s3 cp "$f" "s3://$BUCKET/$key" \
             --endpoint-url "$R2_ENDPOINT" --no-progress \
         && ! aws s3 cp "$f" "s3://$BUCKET/$key" \
             --endpoint-url "$R2_ENDPOINT" --no-progress; then
        echo "upload FAILED after retry: $key"
        failed=$((failed + 1))
        continue
      fi
    fi
    uploaded=$((uploaded + 1))
    bytes=$((bytes + size))
    [[ $kind == cas ]] && echo "$hash" >> "$_BIG"
  done < <(find "$CACHE_DIR/$kind" -type f -size +"${MIN_MB}"M "${MTIME[@]}" 2>/dev/null)
done

# Second pass: action-cache entries, ALL sizes. When an action has an
# oversized output, bazel's own 413'd blob upload makes it skip writing
# the AC entry — so without this pass, big-output actions never become
# cache hits even though the pass above published their blobs. AC files
# are tiny; one that references a missing CAS blob is harmless (bazel
# falls back to executing the action).
#
# Only ACs that reference a big blob can be missing (bazel uploads the
# rest itself), and an ActionResult stores each output digest as a hex
# string, so a fixed-string grep for the pass-1 hashes finds exactly the
# ACs to publish (~6 s over 45k entries on donut). This replaced a full
# listing of the bucket's ac/ prefix + a grep per entry, which grew with
# the bucket and stalled runs for hours.
ac_up=0 ac_skip=0
if [[ -d "$CACHE_DIR/ac" && -s "$_BIG" ]]; then
  while IFS= read -r f; do
    hash=$(basename "$f")
    [[ "$hash" =~ ^[0-9a-f]{64}$ ]] || continue
    key="ac/$hash"
    if [[ "${SKIP_HEAD:-0}" != 1 ]] && aws s3api head-object --bucket "$BUCKET" --key "$key" \
         --endpoint-url "$R2_ENDPOINT" >/dev/null 2>&1; then
      ac_skip=$((ac_skip + 1)); continue
    fi
    if [[ $DRY_RUN -eq 1 ]]; then
      echo "would upload $key"
    elif ! aws s3 cp "$f" "s3://$BUCKET/$key" \
           --endpoint-url "$R2_ENDPOINT" --no-progress >/dev/null; then
      echo "AC upload FAILED: $key"; failed=$((failed + 1)); continue
    fi
    echo "uploaded $key"
    ac_up=$((ac_up + 1))
  done < <(find "$CACHE_DIR/ac" -type f "${MTIME[@]}" -print0 2>/dev/null \
             | xargs -0 -r grep -lF -f "$_BIG" 2>/dev/null || true)
fi

echo "done: $uploaded uploaded ($((bytes / 1024 / 1024)) MB), $skipped already present, $failed failed; AC: $ac_up uploaded, $ac_skip present"
[[ $failed -eq 0 ]]
