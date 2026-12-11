/* Normal in-range keys only. Observes complete equality value; no server or external address. */
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
typedef struct{unsigned char*data;uint64_t cap,len;} Vec;
extern unsigned char sla__view_eq_vec(Vec*,Vec*,uint64_t,uint64_t);
enum{K=32,S=256};static unsigned char a[K][S],b[K][S];static Vec av[K],bv[K];
static uint64_t now(void){struct timespec t;if(clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t))exit(1);return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;}
int main(int ac,char**v){if(ac!=4)return 1;unsigned n=(unsigned)strtoul(v[1],NULL,10),kind=(unsigned)strtoul(v[2],NULL,10),calls=(unsigned)strtoul(v[3],NULL,10);if(n>128||kind>5||calls<32||calls>2000000)return 2;
 unsigned ok[K];for(unsigned k=0;k<K;k++){unsigned off=3+k%11;for(unsigned i=0;i<n;i++)a[k][i]=b[k][off+i]=(unsigned char)(3*k+17*i+31);av[k]=(Vec){a[k],S,n};bv[k]=(Vec){b[k],S,off+n+5};
 if(kind>=1&&kind<=3&&n)b[k][off+(kind==1?0:kind==2?n/2:n-1)]^=0x35;
 if(kind==4)av[k].len=n+1;
 if(kind==5){av[k].data=b[k]+off;}
 ok[k]=av[k].len==n&&!memcmp(av[k].data,bv[k].data+off,n);
 if((unsigned)sla__view_eq_vec(&av[k],&bv[k],off,n)!=ok[k])return 3;}
 unsigned oks=0;for(unsigned k=0;k<K;k++)oks+=ok[k];uint64_t t=now(),sum=0;for(unsigned i=0;i<calls;i++){unsigned k=(i*17)&31;sum+=sla__view_eq_vec(&av[k],&bv[k],3+k%11,n);}uint64_t elapsed=now()-t;if(calls%K||sum!=(uint64_t)calls/K*oks)return 4;
 printf("%u,%u,%u,%llu,%.6f\n",n,kind,calls,(unsigned long long)sum,(double)elapsed/(double)calls);return 0;}
