#!/bin/bash
set -u
WORK=${WORK:?} SA_BASE=${SA_BASE:?} SA_NEW=${SA_NEW:?}
SRC=${SLAREDIS_SRC:?} STD=${SA_STD_DIR_PLAIN:?}
export SA_POLICY_JSON='{"permissions":{"net":{"mode":"allow"},"env":{"mode":"allow"},"fs":{"mode":"allow"}}}'
export SA_STD_DIR=$STD HOME=$WORK/home
mkdir -p $WORK/home
gate() {
  objdump -d "$1" > $WORK/gate.dump 2>/dev/null
  local z e k y
  z=$(grep -c "%zmm" $WORK/gate.dump || true)
  e=$(grep -cP ":\t62 [0-9a-f]{2} " $WORK/gate.dump || true)
  k=$(grep -cE "\{k[0-7]|%k[0-7][,)]" $WORK/gate.dump || true)
  y=$(grep -c "%ymm" $WORK/gate.dump || true)
  echo "GATE $2 zmm=$z evex=$e kmask=$k ymm=$y"
  [ "$z" = 0 ] && [ "$e" = 0 ] && [ "$k" = 0 ]
}
cd $SRC || exit 1
$SA_BASE build src/main.sa --release-fast --no-incremental -o $WORK/slaredis-base; echo "BASE_BUILD_RC=$?"
gate $WORK/slaredis-base base; echo "BASE_GATE_RC=$? (expect 1)"
$SA_NEW build src/main.sa --release-fast --no-incremental -o $WORK/slaredis-new; echo "NEW_BUILD_RC=$?"
gate $WORK/slaredis-new new; echo "NEW_GATE_RC=$? (expect 0)"
ls -l $WORK/slaredis-base $WORK/slaredis-new
sha256sum $WORK/slaredis-base $WORK/slaredis-new
SLAREDIS_PORT=16585 SLAREDIS_LOOP_MODEL=poll $WORK/slaredis-new > $WORK/smoke.log 2>&1 &
pid=$!; ok=0
for i in $(seq 1 50); do redis-cli -p 16585 ping 2>/dev/null | grep -q PONG && { ok=1; break; }; kill -0 $pid 2>/dev/null || break; sleep 0.2; done
echo "smoke ready=$ok"
if [ $ok = 1 ]; then redis-cli -p 16585 set k1 v1; redis-cli -p 16585 get k1; redis-cli -p 16585 incr n1; redis-cli -p 16585 incr n1; kill $pid; fi
wait $pid 2>/dev/null; echo "smoke exit=$?"
echo DONE
