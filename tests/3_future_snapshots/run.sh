#!/bin/bash
set -x

# this test checks that snapshots taken while the clock was set ahead don't
# stop sanoid from taking new snapshots once the clock is right again, don't
# count towards the snapshots to keep, and are reported by the monitor, and
# that a cache written while the clock was ahead doesn't outlive them

. ../common/lib.sh

POOL_NAME="sanoid-test-3"
POOL_TARGET=""  # root
RESULT="/tmp/sanoid_test_result"
RESULT_CHECKSUM="4051526cd116e0bb3163e3fb7769d851c8f4da51f7186df6252f9b1cad4a7987"

# UTC timestamp of start (2017-10-01 00:00), of the last hourly run before the
# clock jumps ahead, and of the run with the clock a year ahead
START="1506816000"
END="1506985200"
AHEAD="1538352000"

# prepare
setup
checkEnvironment
disableTimeSync

# set timezone
ln -sf /usr/share/zoneinfo/UTC /etc/localtime

mkdir -p "${POOL_TARGET}"
truncate -s 512M "${POOL_TARGET}"/zpool3.img

zpool create -f "${POOL_NAME}" "${POOL_TARGET}"/zpool3.img

function cleanUp {
  zpool export "${POOL_NAME}"
}

# export pool in any case
trap cleanUp EXIT

timestamp=$START
while [ $timestamp -le $END ]; do
    setdate $timestamp; date; "${SANOID}" --cron --verbose --cache-ttl=2592000
    timestamp=$((timestamp+3600))
done

# one run with the clock a year ahead
setdate $AHEAD; date; "${SANOID}" --cron --verbose

# the clock is right again: a new hourly snapshot must be taken
setdate $((END+3600)); date; "${SANOID}" --cron --verbose

# after the machine was off for half a day, the snapshots from the future
# must not count towards the 36 hourly snapshots to keep
LAST=$((END+13*3600))
setdate $LAST; date; "${SANOID}" --cron --verbose

saveSnapshotList "${POOL_NAME}" "${RESULT}"

failed=0

# hourly daily monthly
# verifySnapshotList exits, so run it in a subshell
( verifySnapshotList "${RESULT}" 38 4 2 "${RESULT_CHECKSUM}" ) || failed=1

"${SANOID}" --monitor-snapshots | grep "dated in the future"
if [ "${PIPESTATUS[0]}" -ne 1 ]; then
    echo "TEST FAILED: the monitor did not warn about snapshots dated in the future" >&2
    failed=1
fi

# write the snapshot cache with the clock ahead once more, then remove the
# snapshots from the future and set the clock right: the cache must not be
# used any more
setdate $AHEAD; date; "${SANOID}" --monitor-snapshots
zfs list -t snapshot -o name -Hr "${POOL_NAME}" | grep "@autosnap_2018-" | xargs -n 1 zfs destroy
setdate $((LAST+60)); date

"${SANOID}" --monitor-snapshots
if [ $? -ne 0 ]; then
    echo "TEST FAILED: the monitor still used a cache written while the clock was ahead" >&2
    failed=1
fi

exit ${failed}
