#!/bin/bash
# Builds and pushes ALL DevStats images in one go: first the 10 "-rust" images (RUST=1), then the 15 Go/common ones.
# Each half is one run of ./images/build_images.sh (it builds every image of the half, then pushes them), tried up
# to 3 times. See BUILDING_IMAGES.md.
#
# Run it on Linux with Docker, from a LOGIN shell (the Go half needs `go` on PATH), detached:
#   TAG=1204 DOCKER_USER=lukaszgryglicki nohup setsid bash -lc ./images/build_all_images.sh > /dev/null 2>&1 < /dev/null &
# Follow it:
#   grep -n "attempt .* rc=\|_BUILD_EXIT\|ALL_DONE" /tmp/build_images_1204_{rust,go}.log
#   grep -c "^latest: digest: " /tmp/build_images_1204_{rust,go}.log     (10 and 15 when everything is pushed)
#
# TAG         suffix of the log names (default: month and day, e.g. 1204)
# LOGDIR      where the two logs go (default: /tmp)
# PROD_ONLY=1 only devstats-prod{,-rust} and devstats-minimal-prod{,-rust} (4 images): enough when only data used by
#             the prod sync/provision pods changed (e.g. projects.yaml)
# Any SKIP_* / IMAGE_TAG setting of ./images/build_images.sh is passed through. SKIP_PATRONI=1 is always set.
# The trees of devstats, devstatscode, devstats-reports, velocity and devstats-docker-images are packed AS THEY ARE
# (uncommitted changes included): commit and push first.
if [ -z "${DOCKER_USER}" ]
then
  echo "$0: you need to set docker user via DOCKER_USER=username"
  exit 1
fi
cd "$(dirname "$0")/.." || exit 1
LOGDIR=${LOGDIR:-/tmp}
TAG=${TAG:-$(date -u +%m%d)}
EXTRA=""
[ -n "$PROD_ONLY" ] && EXTRA="SKIP_TEST=1 SKIP_GRAFANA=1 SKIP_TESTS=1 SKIP_STATIC=1 SKIP_REPORTS=1 SKIP_API=1"
for mode in rust go; do
  log=$LOGDIR/build_images_${TAG}_$mode.log
  : > "$log"
  rc=1
  for attempt in 1 2 3; do
    echo "=== $mode attempt $attempt start $(date -u +%FT%TZ)" >> "$log"
    if [ "$mode" = rust ]; then
      env $EXTRA RUST=1 SKIP_PATRONI=1 ./images/build_images.sh >> "$log" 2>&1
    else
      env $EXTRA SKIP_PATRONI=1 ./images/build_images.sh >> "$log" 2>&1
    fi
    rc=$?
    echo "=== $mode attempt $attempt rc=$rc $(date -u +%FT%TZ)" >> "$log"
    [ "$rc" -eq 0 ] && break
    sleep 30
  done
  echo "${mode^^}_BUILD_EXIT=$rc" >> "$log"
done
echo "ALL_DONE $(date -u +%FT%TZ)" >> "$LOGDIR/build_images_${TAG}_go.log"
