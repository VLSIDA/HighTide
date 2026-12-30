#!/bin/bash
# Phased NRP rebuild queue for the 2027Q1 toolchain validation (copied from the 26Q4 rebuild runner).
# Run from the repo root: nohup setsid bash k8s/phased_queue.sh >> scratch/rebuild_queue.log 2>&1 &
# Inputs (gitignored scratch/): rebuild_queue.txt = "plat leaf" lines; rebuild_state.txt = persisted state.
# Each pod is sized to its phase so it stays inside NRP's 20 % utilization floor:
#   synth : <design>_synth   2 CPU / 12Gi (bp_quad 24Gi)
#   place : <design>_place   4 CPU / 16Gi                         -- only when conf mem > 24Gi
#   grt   : <design>_grt     4 CPU / clamp(conf_mem/2, 16, 64)Gi -- only when conf mem > 24Gi
#   full  : <design>_gallery sized by k8s/design_resources.conf (route peak)
# Caps: MAX_SYNTH, MAX_GRT, MAX_FULL concurrent; at most 3 wide (>=16 CPU) pods account-wide.
# State persists in scratch/rebuild_state.txt ("plat leaf state" lines) so the queue can restart.
# 2026-12-29 resume after the utilization pause: place/grt pods 4 -> 2 CPU (CTS/repair is mostly single-threaded), concurrency 6/6/6 -> 3/4/4, wide cap 3 -> 2.
cd /home/mrg/HighTide/upgrade-2027q1
NS=vlsida; BR=upgrade-2027Q1
MAX_SYNTH=${MAX_SYNTH:-3}; MAX_GRT=${MAX_GRT:-4}; MAX_FULL=${MAX_FULL:-4}; WIDE_CAP=2
SF=scratch/rebuild_state.txt
mapfile -t QUEUE < <(grep -vE '^\s*(#|$)' scratch/rebuild_queue.txt)
declare -A state
for q in "${QUEUE[@]}"; do state[$q]=pending; done
[ -f $SF ] && while read p l s; do [ -n "$s" ] && state["$p $l"]=$s; done < $SF
save() { : > $SF.tmp; for q in "${QUEUE[@]}"; do echo "$q ${state[$q]}" >> $SF.tmp; done; mv $SF.tmp $SF; }
jn() { echo "mrg-hightide-$1-$2$3" | tr '[:upper:]_' '[:lower:]-' | cut -c1-63; }
jstat() { kubectl get job "$1" -n $NS -o jsonpath='{.status.succeeded}/{.status.failed}/{.status.active}' 2>/dev/null; }
res_of() { # prints "cpu memGi" of the build container for the full job
  k8s/run.sh --branch $BR --dry-run $1 $2 2>/dev/null | awk '
    /^ *cpu:/{v=$2; gsub(/"/,"",v); if (v !~ /m$/ && v+0>c) c=v+0}
    /^ *memory:/{v=$2; gsub(/"/,"",v); if (v ~ /Gi$/) {sub(/Gi/,"",v); if (v+0>m) m=v+0}}
    END{print c+0, m+0}'; }
wide_now() { kubectl get pods -n $NS -l user=mrg --field-selector=status.phase!=Succeeded,status.phase!=Failed \
  -o jsonpath='{range .items[*]}{.spec.containers[0].resources.requests.cpu}{"\n"}{end}' 2>/dev/null | awk '$1+0>=16' | wc -l; }
count() { local n=0; for q in "${QUEUE[@]}"; do [ "${state[$q]}" = "$1" ] && n=$((n+1)); done; echo $n; }
# check a job; sets R to ok|fail|run
check() { local st succ rest f act; st=$(jstat $1); succ=${st%%/*}; rest=${st#*/}; f=${rest%%/*}; act=${rest#*/}
  if [ "$succ" = 1 ]; then R=ok; elif [ "${f:-0}" -ge 2 ] || { [ "${f:-0}" -ge 1 ] && [ -z "$act" ]; }; then R=fail; else R=run; fi; }
submit() { # $1 suffix-for-name $2.. run.sh args ; returns 0 on submit
  local name=$1; shift; kubectl delete job $name -n $NS --ignore-not-found >/dev/null 2>&1
  k8s/run.sh --branch $BR "$@" 2>&1 | grep -q submitted; }
echo "$(date -u +%T) queue (v2) start: ${#QUEUE[@]} designs"
while :; do
  for q in "${QUEUE[@]}"; do
    set -- $q
    case ${state[$q]} in
      synth) check $(jn $1 $2 -synth)
        [ $R = ok ] && { state[$q]=synthok; echo "$(date -u +%T) $q synth done"; }
        [ $R = fail ] && { state[$q]=failed; echo "$(date -u +%T) $q SYNTH FAILED"; } ;;
      place) check $(jn $1 $2 -place)
        [ $R = ok ] && { state[$q]=placeok; echo "$(date -u +%T) $q place done"; }
        [ $R = fail ] && { state[$q]=failed; echo "$(date -u +%T) $q PLACE FAILED"; } ;;
      grt) check $(jn $1 $2 -grt)
        [ $R = ok ] && { state[$q]=grtok; echo "$(date -u +%T) $q grt done"; }
        [ $R = fail ] && { state[$q]=failed; echo "$(date -u +%T) $q GRT FAILED"; } ;;
      full) check $(jn $1 $2)
        [ $R = ok ] && { state[$q]=done; echo "$(date -u +%T) $q COMPLETE"; }
        [ $R = fail ] && { state[$q]=failed; echo "$(date -u +%T) $q FAILED"; } ;;
    esac
  done
  # synthok -> place (big designs) or full (small)
  for q in "${QUEUE[@]}"; do
    [ "${state[$q]}" = synthok ] || continue
    set -- $q; read c m < <(res_of $1 $2)
    if [ "${m:-0}" -gt 24 ]; then
      [ "$(count place)" -lt $MAX_GRT ] || continue
      pm=16; case $2 in bp_quad|floonoc|snitch_cluster) pm=48;; esac   # bp_quad floorplan OOM-killed at 16Gi (2026-12-08); floonoc/snitch place pinned at 16Gi for 38 h (2026-12-15)
      submit $(jn $1 $2 -place) --stage place --cpu 2 --mem ${pm}Gi $1 $2 && { state[$q]=place; echo "$(date -u +%T) $q place submitted (2 cpu, ${pm}Gi)"; }
    else
      state[$q]=grtok
    fi
  done
  # placeok -> grt
  for q in "${QUEUE[@]}"; do
    [ "${state[$q]}" = placeok ] || continue
    set -- $q; read c m < <(res_of $1 $2)
    if :; then
      [ "$(count grt)" -lt $MAX_GRT ] || continue
      gm=$(( m / 2 )); [ $gm -lt 16 ] && gm=16; [ $gm -gt 64 ] && gm=64
      [ "$2" = bp_quad ] && gm=$m   # bp_quad-asap7 GRT thrashed at 64Gi (2026-12-08)
      submit $(jn $1 $2 -grt) --stage grt --cpu 2 --mem ${gm}Gi $1 $2 && { state[$q]=grt; echo "$(date -u +%T) $q grt submitted (2 cpu, ${gm}Gi)"; }
    else
      state[$q]=grtok
    fi
  done
  # grtok -> full
  for q in "${QUEUE[@]}"; do
    [ "${state[$q]}" = grtok ] || continue
    [ "$(count full)" -lt $MAX_FULL ] || break
    set -- $q; read c m < <(res_of $1 $2)
    if [ "${c:-4}" -ge 16 ] && [ "$(wide_now)" -ge $WIDE_CAP ]; then continue; fi
    submit $(jn $1 $2) $1 $2 && { state[$q]=full; echo "$(date -u +%T) $q full submitted (${c} cpu, ${m}Gi)"; }
  done
  # pending -> synth
  for q in "${QUEUE[@]}"; do
    [ "${state[$q]}" = pending ] || continue
    [ "$(count synth)" -lt $MAX_SYNTH ] || break
    set -- $q; sm=12; [ "$2" = bp_quad ] && sm=24
    submit $(jn $1 $2 -synth) --stage synth --cpu 2 --mem ${sm}Gi $1 $2 && { state[$q]=synth; echo "$(date -u +%T) $q synth submitted"; }
  done
  save
  left=0; for s in pending synth synthok place placeok grt grtok full; do left=$(( left + $(count $s) )); done
  [ $left -eq 0 ] && { echo "$(date -u +%T) queue finished: $(count done) done, $(count failed) failed"; exit 0; }
  sleep 120
done
