#!/bin/sh
# Exercise implemented policy invariants on this test's own normal files.
set -eu
archive=$1;libdir=$2;work=$3;repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"; dir=$(mktemp -d "$work/metadata-capability.XXXXXXXX");trap 'rm -rf -- "$dir"' EXIT;cd "$dir"
mkdir approved other
printf alpha >approved/note
printf beta >other/note
printf twelve >single
cat >observer.c <<'C'
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"
#define U(S) (const uint8_t*)(S),strlen(S)
static int check(const char *path,int want,uint64_t size) {
    uint8_t seen=211;uint64_t n=211;
    int exists=sa_std_fs_exists(U(path));
    int maybe=sa_std_fs_try_exists(U(path),&seen);
    int length=sa_std_fs_len(U(path),&n);
    if(want==SA_STD_OK)return !(exists==want && maybe==want && length==want && seen==1 && n==size);
    if(want==SA_STD_ERR_NOT_FOUND)return !(exists==want && maybe==SA_STD_OK && seen==0 && length==want && n==0);
    return !(exists==want && maybe==want && length==want && seen==0 && n==0);
}
int main(int argc,char **argv) {
 if(argc!=2)return 78;
 if(!strcmp(argv[1],"none")||!strcmp(argv[1],"deny")){
    if(check("approved/note",SA_STD_ERR_PERMISSION_DENIED,0))return 1;
 } else if(!strcmp(argv[1],"all")){
    if(check("approved/note",SA_STD_OK,5)||check("other/note",SA_STD_OK,4))return 2;
 } else {
    if(check("approved/note",SA_STD_OK,5)||check("single",SA_STD_OK,6))return 3;
    if(check("other/note",SA_STD_ERR_PERMISSION_DENIED,0))return 4;
    if(check("approved/not-yet-created",SA_STD_ERR_NOT_FOUND,0))return 5;
    // Normal host maintenance: rename our own two grants, without replacing
    // anything. Existing authority continues addressing the pinned objects.
    if(rename("approved","renamed-approved")||rename("single","renamed-single"))return 6;
    if(check("approved/note",SA_STD_OK,5)||check("single",SA_STD_OK,6))return 7;
    if(check("other/note",SA_STD_ERR_PERMISSION_DENIED,0))return 8;
 }
 printf("PASS metadata %s\n",argv[1]);return 0;
}
C
cc -I"$repo/src/runtime" observer.c "$archive" -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lpthread -ldl -lz -o observer
unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
./observer none
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"deny"}}}' ./observer deny
SA_POLICY_ALLOW_ALL=1 ./observer all
SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow-list","read":["approved","single"]}}}' ./observer scoped
