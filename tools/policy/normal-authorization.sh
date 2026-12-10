#!/bin/sh
# Check a patched static runtime only, using ordinary workspace-owned files.
# Usage: normal-authorization.sh /absolute/libsa_std.a /absolute/icu-libdir /work/directory
set -eu
archive=$1;libdir=$2;work=$3;repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"; fixture=$(mktemp -d "$work/ordinary-policy.XXXXXXXX");trap 'rm -rf -- "$fixture"' EXIT;cd "$fixture"
printf 'ordinary fixture\n' >owned.txt
printf '%s\n' 'int fixture_value(void) { return 7; }' >fixture.c
cc -shared -fPIC -o libfixture.so fixture.c
cat >main.c <<'C'
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include "sa_std.h"
int main(int argc, char **argv) {
  if (argc != 2) return 99;
  const char *mode=argv[1];
  const uint8_t text[]="owned.txt",lib[]="./libfixture.so",symbol[]="fixture_value";
  int rc; uint64_t file=999, handle=999;void *address=(void*)(uintptr_t)1;
  int want_read=strcmp(mode,"missing")!=0 && strcmp(mode,"deny")!=0;
  int want_native=strcmp(mode,"trusted")==0;
  rc=sa_std_fs_open_read(text,sizeof(text)-1,&file);
  if (rc!=(want_read?SA_STD_OK:SA_STD_ERR_PERMISSION_DENIED) || (!want_read && file!=0)) return 11;
  if (want_read) {
    uint8_t data[40];uint64_t n=0;
    if (sa_std_read(file,data,sizeof(data),&n)!=SA_STD_OK || n!=17 || memcmp(data,"ordinary fixture\n",17) || sa_std_close(file)!=SA_STD_OK) return 12;
  }
  rc=sa_dl_open(lib,sizeof(lib)-1,&handle);
  if(rc!=(want_native?SA_STD_OK:SA_STD_ERR_PERMISSION_DENIED) || (!want_native && handle!=0)) return 13;
  rc=sa_dl_sym(handle,symbol,sizeof(symbol)-1,&address);
  if(rc!=(want_native?SA_STD_OK:SA_STD_ERR_PERMISSION_DENIED) || (!want_native && address!=0)) return 14;
  if(want_native && (!address || ((int(*)(void))address)()!=7 || sa_dl_close(handle)!=SA_STD_OK)) return 15;
  printf("PASS %s\n",mode);return 0;
}
C
cc -I"$repo/src/runtime" main.c "$archive" -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o policy-demo
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./policy-demo missing
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./policy-demo deny
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow"}}}' ./policy-demo read
SA_POLICY_JSON='{"permissions":{"net":{"mode":"allow"},"fs":{"mode":"allow"},"env":{"mode":"allow"},"run":{"mode":"allow"},"time":{"mode":"allow"},"random":{"mode":"allow"}}}' ./policy-demo managed
SA_POLICY_ALLOW_ALL=1 ./policy-demo trusted
set +e
SA_POLICY_ALLOW_ALL=1 SA_POLICY_JSON='{"permissions":{}}' ./policy-demo wrong >conflict.out 2>&1
rc=$?
set -e
test "$rc" -eq 2
grep -q 'conflicts' conflict.out
printf 'PASS conflicting configuration rejected at startup\n'
