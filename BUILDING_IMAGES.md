# Building and publishing the DevStats images

Step-by-step procedure for building all DevStats container images and pushing them to Docker Hub.
`cncf/devstats-helm`:`ADDING_NEW_PROJECTS.md` and the other recipes refer to this file.

## What is built

`images/build_images.sh` is run twice. The two runs build and push 25 images.

| Run | Images |
|---|---|
| `RUST=1` (binaries from `cncf/devstatscode`:`rust`) | `devstats-test-rust`, `devstats-prod-rust`, `devstats-minimal-test-rust`, `devstats-minimal-prod-rust`, `devstats-tests-rust`, `devstats-static-test-rust`, `devstats-static-prod-rust`, `devstats-reports-rust`, `devstats-api-prod-rust`, `devstats-api-test-rust` |
| default (Go binaries) | the same ten names without `-rust`, and five images that hold no DevStats binary: `devstats-grafana`, `devstats-static-cdf`, `devstats-static-graphql`, `devstats-static-default`, `backups-page` |

The database image `devstats-patroni-18-hll` is built only without `SKIP_PATRONI=1`. It is not part of a normal build.

What runs on which image in the `devstats-prod` namespace (`devstats-test` uses the `-test` names):

| Image | Used by |
|---|---|
| `devstats-minimal-prod-rust` | the sync CronJob of every project |
| `devstats-prod-rust` | the affiliations CronJob of every project, provisioning pods |
| `devstats-api-prod-rust` | the API deployment |
| `devstats-reports-rust`, `devstats-tests-rust` | the reports and tests pods |
| `devstats-grafana` | the Grafana deployment of every project |
| `devstats-static-prod`, `devstats-static-cdf`, `devstats-static-default`, `backups-page` | static pages |

The Go images with DevStats binaries (`devstats-prod`, `devstats-minimal-prod`, ...) are not deployed. They are the
roll-back path.

**Pushing is deploying.** Everything pulls the tag `latest` with `imagePullPolicy: Always`. Every CronJob run that
starts after the push uses the new image. Pods that keep running (API, Grafana, static pages) get it when they are
restarted.

## Requirements

- Linux with Docker (BuildKit). Docker does not run on FreeBSD: use the Ubuntu VM.
- Go and `make` for the Go run. It compiles five binaries (`replacer`, `sqlitedb`, `runq`, `api`, `calc_metric`) on
  the build machine itself. Everything else is compiled inside Docker.
- `docker login` as the Docker Hub user who owns the images (`DOCKER_USER`).
- These repositories next to each other: `devstats`, `devstatscode`, `devstats-reports`, `velocity`,
  `devstats-docker-images`.

The maintainer's build machine is the bhyve VM `dockaws` (Ubuntu 26.04, Docker 29, Go 1.27 in `/usr/local/go/bin`,
16 CPUs, 32 GB). The trees of the FreeBSD host are mounted in it: `~/go/src/github.com/cncf` in the VM is the same
directory as on the host, so nothing has to be pulled in the VM.

## 1. Before the build

Commit and push everything first. The script packs the working trees as they are, uncommitted changes included.

On the build machine:

```
ssh ubuntu@dockaws
cd ~/go/src/github.com/cncf/devstats-docker-images
for r in devstats devstatscode devstats-reports velocity devstats-docker-images; do
  echo "$r: $(git -C ../$r log --oneline -1) | changed files: $(git -C ../$r status --porcelain | wc -l)"
done
```

Every line must show the commit you expect and `changed files: 0`.

For a possible roll-back, note what the registry serves now (see "Roll back"):

```
for i in devstats-minimal-prod-rust devstats-prod-rust devstats-api-prod-rust; do
  echo "$i $(docker buildx imagetools inspect lukaszgryglicki/$i:latest | grep '^Digest')"
done
```

## 2. Build and push

All 25 images in one go, detached, with logs (use any tag you like for the log names):

```
TAG=1204 DOCKER_USER=lukaszgryglicki nohup setsid bash -lc ./images/build_all_images.sh > /dev/null 2>&1 < /dev/null &
TAG=1204 nohup setsid ./images/vm_memguard.sh > /dev/null 2>&1 < /dev/null &
```

The second line is the memory guard. Start it when you build in the bhyve VM (see "Memory guard"). `bash -lc` gives
the build a login shell, so that `go` is on `PATH`.

The same by hand, one run after the other, from a login shell:

```
RUST=1 SKIP_PATRONI=1 DOCKER_USER=lukaszgryglicki ./images/build_images.sh 2>&1 | tee /tmp/build_images_rust.log
SKIP_PATRONI=1 DOCKER_USER=lukaszgryglicki ./images/build_images.sh 2>&1 | tee /tmp/build_images_go.log
```

Each run builds all its images first and pushes them at its end. So the ten `-rust` images, the ones production
runs, are live before the Go run starts.

Time: about 20 minutes when Docker has most layers cached (2026-12-04: Rust run 11 minutes, Go run 10), about 40
minutes when more has to be rebuilt, about 90 minutes with an empty Docker cache.

Follow the detached build:

```
grep -n "attempt .* rc=\|_BUILD_EXIT\|ALL_DONE" /tmp/build_images_1204_{rust,go}.log
grep -c "^latest: digest: " /tmp/build_images_1204_{rust,go}.log
```

It is finished when the Go log ends with `ALL_DONE`. Both logs must have `..._BUILD_EXIT=0`, and the second command
must print 10 and 15: the number of images pushed by each run.

## 3. Check what was pushed

The registry serves the image the build pushed (the digests must be equal):

```
sed -n '/devstats-minimal-prod-rust\]/,/^latest: digest: /p' /tmp/build_images_1204_rust.log | tail -1
docker buildx imagetools inspect lukaszgryglicki/devstats-minimal-prod-rust:latest | grep '^Digest'
```

The binaries come from the commit you pushed (the first line a DevStats tool prints):

```
docker run --rm --network=none --entrypoint /usr/bin/gha2db lukaszgryglicki/devstats-minimal-prod-rust:latest | head -1
```

It prints `Compiled <date>, commit: <devstatscode commit> on ... using rustc_...`.

The build leaves the working trees as they were: `git status` in the five repositories shows no change (the five
binaries that `make` builds in `devstatscode` are ignored by git).

## 4. After the push

- CronJobs (sync, affiliations, backups, vacuum): nothing to do. Their next run pulls the new image.
- API: `kubectl -n devstats-prod rollout restart deployment devstats-api` (and the same in `devstats-test`), when the
  API or the metrics it serves changed.
- Grafana pods: only when the Grafana image changed (`images/Dockerfile.grafana`). Recreate them as described in
  `cncf/devstats`:`ADDING_NEW_PROJECTS.md`, "Update shared Grafana data".
- New dashboards, icons or the tools the Grafana pods run at start are not in the images. They are published
  separately: the same section of that file.
- Optional: `[RUST=1] DOCKER_USER=... ./images/remove_images.sh` removes the local copies of the images.

## Roll back

Nothing is rebuilt. Point `latest` back to the digest you noted before the build:

```
docker buildx imagetools create -t lukaszgryglicki/devstats-minimal-prod-rust:latest \
  lukaszgryglicki/devstats-minimal-prod-rust@sha256:<old digest>
```

CronJobs use it from their next run on.

## Options

All of them are environment variables of `images/build_images.sh`. `images/build_all_images.sh` passes them through.

| Variable | Effect |
|---|---|
| `DOCKER_USER` | Docker Hub user, required |
| `RUST=1` | the ten `-rust` images instead of the Go and common ones |
| `SKIP_TEST=1`, `SKIP_PROD=1` | no images for the test or for the prod namespace |
| `SKIP_FULL=1`, `SKIP_MIN=1` | no full images (`devstats-test`, `devstats-prod`), no minimal ones |
| `SKIP_GRAFANA=1`, `SKIP_TESTS=1`, `SKIP_STATIC=1`, `SKIP_REPORTS=1`, `SKIP_API=1`, `SKIP_PATRONI=1` | no image of that kind |
| `SKIP_PUSH=1` | build only |
| `IMAGE_TAG=xyz` | build and push `name:xyz` instead of `name:latest`, to try images without deploying them |
| `PROD_ONLY=1` (only `build_all_images.sh`) | only `devstats-prod{,-rust}` and `devstats-minimal-prod{,-rust}`: enough when only data used by the prod sync and provisioning pods changed |

`DOCKER_USER=... ./images/build_rust_bins.sh [dir]` builds only the static Rust binaries (into `./rust-bins/`).

## Memory guard

This matters only for a VM whose host cannot take memory back. The maintainer's FreeBSD host has no swap, and bhyve
has no balloon: every page the VM touches once stays in use on the host until the VM is restarted. An image build
fills the VM's page cache up to the size of the VM. When the host then runs out of memory it kills the VM
(2026-11-20).

`images/vm_memguard.sh` prevents that. Every 15 seconds it looks at `MemFree` in the VM and drops the clean page
cache when it is below `THRESHOLD_MB` (default 20000). Linux then reuses pages it already touched and the memory of
the VM on the host stays flat. The build gets a little slower. The guard needs passwordless `sudo`, writes
`vm_memguard_<TAG>.log` next to the build logs and ends when the build is finished.

## When something fails

- The number after `|| exit` in `images/build_images.sh` names the step that failed. It is the exit code of the run.
- A failed run can be started again. Docker reuses what is already built. `build_all_images.sh` tries each run three
  times by itself.
- Nothing is pushed before all images of a run are built: a run that fails while building leaves the registry as
  it was. A run that fails while pushing has already published the images before the failed one. Start it again.
