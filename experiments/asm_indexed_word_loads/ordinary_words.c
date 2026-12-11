/* All 4,096 checks index valid words in an owned array. Never observes raw
 * addresses outside the array. Compare mathematical results and defined x86
 * arithmetic flags separately from the candidate's own implementation. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
typedef struct {uint64_t cx,r11,flags,value;} Output;
extern uint64_t off_live(Output*,uint64_t*,uint64_t),on_live(Output*,uint64_t*,uint64_t);
extern uint64_t off_dead(Output*,uint64_t*,uint64_t),on_dead(Output*,uint64_t*,uint64_t);
static void ok(int v){if(!v){fputs("normal machine witness failed\n",stderr);exit(2);}}
int main(void){
    uint64_t a[257];for(unsigned i=0;i<257;i++)a[i]=((uint64_t)i*UINT64_C(0x9373bc59f06c2179))^(i%3?0:UINT64_C(0x88ee62));
    const uint64_t mask=UINT64_C(0x8d5); /* OF SF ZF AF PF CF */
    for(unsigned i=0;i<4096;i++){
        uint64_t k=(uint64_t)((i*131u+7u)%257u);Output x,y;
        ok(off_live(&x,a,k)==a[k] && on_live(&y,a,k)==a[k]);ok(x.cx==8*k&&y.cx==x.cx);
        ok(x.r11==(uintptr_t)&a[k] && y.r11==x.r11);ok(x.value==a[k]&&y.value==x.value);ok((x.flags&mask)==(y.flags&mask));
        ok(off_dead(&x,a,k)==a[k]&&on_dead(&y,a,k)==a[k]);ok(x.cx==k&&y.cx==x.cx&&x.r11==a[k]&&y.r11==x.r11);
        ok((x.flags&mask)==(y.flags&mask));ok(x.value==a[k]&&y.value==x.value);
    }
    puts("PASS 4096 owned positions x both rewrite forms x original/candidate; words, address, scratch registers and defined flags on normal returns");
}
