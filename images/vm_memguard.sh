#!/bin/bash
# Memory guard for image builds inside a VM whose host cannot take memory back (bhyve on a FreeBSD host without
# swap: every page the guest touches once, page cache included, stays resident on the host until the VM restarts).
# During an image build the guest's page cache grows to the size of the VM; a host that is short of memory then
# kills the VM. The guard drops the guest's CLEAN page cache whenever MemFree falls below THRESHOLD_MB, so Linux
# reuses pages it already touched. Harmless for the build (cached file data only), which gets a bit slower.
# Needs passwordless sudo. See BUILDING_IMAGES.md.
#
# Run it next to ./images/build_all_images.sh with the same TAG and LOGDIR, detached:
#   TAG=1204 nohup setsid ./images/vm_memguard.sh > /dev/null 2>&1 < /dev/null &
# It ends when the Go log of the build has ALL_DONE, or after HOURS.
#
# TAG           the build tag (required)
# LOGDIR        where the build logs are and where vm_memguard_<TAG>.log goes (default: /tmp)
# THRESHOLD_MB  default 20000 (about half of the VM's memory works well)
# HOURS         default 2
TAG=${TAG:?set TAG to the build tag, e.g. TAG=1204}
THRESHOLD_MB=${THRESHOLD_MB:-20000}
HOURS=${HOURS:-2}
LOGDIR=${LOGDIR:-/tmp}
LOG=$LOGDIR/vm_memguard_${TAG}.log
GO_LOG=$LOGDIR/build_images_${TAG}_go.log
echo "$(date -u +%FT%TZ) vm memguard started (pid $$), threshold ${THRESHOLD_MB} MB, at most ${HOURS} h" >> "$LOG"
for i in $(seq 1 $((HOURS * 240))); do
  free_mb=$(awk '/^MemFree:/ {printf "%d", $2/1024}' /proc/meminfo)
  if [ "$free_mb" -lt "$THRESHOLD_MB" ]; then
    sync
    echo 1 | sudo -n tee /proc/sys/vm/drop_caches > /dev/null
    after_mb=$(awk '/^MemFree:/ {printf "%d", $2/1024}' /proc/meminfo)
    echo "$(date -u +%FT%TZ) MemFree ${free_mb} -> ${after_mb} MB (dropped the clean page cache)" >> "$LOG"
  fi
  grep -q '^ALL_DONE' "$GO_LOG" 2>/dev/null && break
  sleep 15
done
echo "$(date -u +%FT%TZ) vm memguard ended" >> "$LOG"
