#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
typedef struct {const unsigned char *buf; uint64_t cap,len;} vec;
typedef struct {unsigned char ok, pad[7]; int64_t v;} result;
typedef uint64_t (*hash_fn)(vec*,uint64_t,uint64_t,uint64_t,uint64_t);
extern uint64_t before_sla__siphash13_span(vec*,uint64_t,uint64_t,uint64_t,uint64_t),after_sla__siphash13_span(vec*,uint64_t,uint64_t,uint64_t,uint64_t);
typedef result* (*parse_fn)(result*,vec*,uint64_t,uint64_t);
extern result* before_sla__parse_i64_range__sret(result*,vec*,uint64_t,uint64_t),*after_sla__parse_i64_range__sret(result*,vec*,uint64_t,uint64_t);
static uint64_t rot(uint64_t a,unsigned n){return (a<<n)|(a>>(64-n));}
static void round_one(uint64_t *a,uint64_t *b,uint64_t *c,uint64_t *d){
 *a+=*b;*b=rot(*b,13)^*a;*a=rot(*a,32);
 *c+=*d;*d=rot(*d,16)^*c;
 *a+=*d;*d=rot(*d,21)^*a;
 *c+=*b;*b=rot(*b,17)^*c;*c=rot(*c,32);
}
static uint64_t reference(const unsigned char*p,uint64_t n,uint64_t k0,uint64_t k1){
 uint64_t v0=k0^0x736f6d6570736575ull,v1=k1^0x646f72616e646f6dull,v2=k0^0x6c7967656e657261ull,v3=k1^0x7465646279746573ull;
 uint64_t i=0,m;while(i+8<=n){memcpy(&m,p+i,8);v3^=m;round_one(&v0,&v1,&v2,&v3);v0^=m;i+=8;}
 m=n<<56;for(unsigned j=0;i<n;i++,j++)m|=(uint64_t)p[i]<<(8*j);
 v3^=m;round_one(&v0,&v1,&v2,&v3);v0^=m;v2^=255;
 for(int r=0;r<3;r++)round_one(&v0,&v1,&v2,&v3);return v0^v1^v2^v3;
}
int main(void){
 unsigned char bytes[96];for(size_t i=0;i<sizeof bytes;i++)bytes[i]=(unsigned char)(37*i+13);
 vec v={bytes,96,96};hash_fn hash[2]={before_sla__siphash13_span,after_sla__siphash13_span};parse_fn parse[2]={before_sla__parse_i64_range__sret,after_sla__parse_i64_range__sret};
 unsigned ncheck=0;
 for(int h=0;h<2;h++)for(uint64_t off=0;off<4;off++)for(uint64_t len=0;len<77;len++)for(uint64_t k=1;k<=3;k++){
  uint64_t a=hash[h](&v,off,len,19*k,19601*k),b=reference(bytes+off,len,19*k,19601*k);
  if(a!=b){fprintf(stderr,"hash case before/after=%d offset=%lu length=%lu seed=%lu differs\n",h,off,len,k);return 4;}ncheck++;}
 const char*values[]={"0","1","-1","42","-1208","123456789","9223372036854775807","-9223372036854775808"};
 for(int h=0;h<2;h++)for(size_t k=0;k<sizeof values/sizeof *values;k++){
  char padded[40];snprintf(padded,sizeof padded,"ab%s!",values[k]);v.buf=(void*)padded;v.cap=v.len=strlen(padded);
  result r={0};result*rp=parse[h](&r,&v,2,2+strlen(values[k]));if(rp!=&r||!r.ok||r.v!=strtoll(values[k],0,10)){fprintf(stderr,"decimal case %zu differs on arm %d\n",k,h);return 5;}ncheck++;}
 printf("PASS %u per-function compares: true baseline/candidate app code against ordinary independent hash and signed-decimal values\n",ncheck);return 0;
}
