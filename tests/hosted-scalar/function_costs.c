#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <inttypes.h>
#include <string.h>
#include <time.h>
typedef struct {uint8_t *p;uint64_t cap,n;} Vec;
typedef struct {uint8_t ok,pad[7];int64_t value;} Dec;
typedef struct {uint8_t ok,pad[7];uint64_t end,next;} Line;
extern uint64_t sla__siphash13_span(Vec *,uint64_t,uint64_t,uint64_t,uint64_t);
extern Dec *sla__parse_i64_range__sret(Dec *,Vec *,uint64_t,uint64_t);
extern Line *sla__find_line__sret(Line *,Vec *,uint64_t);
extern uint8_t sla__view_eq_vec(Vec *,Vec *,uint64_t,uint64_t);
extern void *sla__view_parse(Vec *,uint64_t);
extern void sa_mem_free(void *);
#include "siphash13_reference.h"
#define N 64
static uint8_t key[N][24],digits[N][32],request[N][80];static uint64_t num[N],hash[N],offset[N];static Vec keys[N],ds[N],buf[N];
static uint8_t *field_ptr(void *p,unsigned o){uint8_t *q;memcpy(&q,(uint8_t*)p+o,sizeof q);return q;}
static uint64_t field_u64(void *p,unsigned o){uint64_t q;memcpy(&q,(uint8_t*)p+o,sizeof q);return q;}
static uint64_t tick(void){struct timespec t;if(clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t))exit(8);return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;}
int main(int argc,char**argv){
 if(argc!=3)return 7;int which=atoi(argv[1]),cycles=atoi(argv[2]);if(which<0||which>4||cycles<1)return 7;
 for(unsigned i=0;i<N;i++){
  num[i]=1+(237791ull*i)%3000000;int kn=snprintf((char*)key[i],24,"bench%u",1000+i);keys[i]=(Vec){key[i],kn,kn};
  int n=snprintf((char*)digits[i],32,"%"PRIu64,num[i]);ds[i]=(Vec){digits[i],n,n};
  int bytes=snprintf((char*)request[i],80,"*2\r\n$4\r\nINCR\r\n$%d\r\n%s\r\n",kn,key[i]);buf[i]=(Vec){request[i],bytes,bytes};
  offset[i]=strstr((char*)request[i],(char*)key[i])-(char*)request[i];hash[i]=reference(key[i],kn,19,19601);
 }
 uint64_t oracle=0;for(unsigned i=0;i<N;i++)switch(which){
  case 0:oracle+=hash[i];break;case 1:oracle+=num[i];break;case 2:oracle+=offset[i]+keys[i].n;break;
  case 3:oracle+=(i%2==0);break;case 4:oracle+=buf[i].n+offset[i]+keys[i].n;break;
 }
 uint64_t sum=0,start=tick();
 for(int rep=0;rep<cycles;rep++)for(unsigned i=0;i<N;i++){
  switch(which){
   case 0:sum+=sla__siphash13_span(&buf[i],offset[i],keys[i].n,19,19601);break;
   case 1:{Dec r={0};if(sla__parse_i64_range__sret(&r,&ds[i],0,ds[i].n)!=&r||r.ok!=1)return 2;sum+=r.value;break;}
   case 2:{Line x={0};if(sla__find_line__sret(&x,&buf[i],offset[i])!=&x||x.ok!=1||x.next!=buf[i].n)return 3;sum+=x.end;break;}
   case 3:sum+=sla__view_eq_vec(&keys[i^((i%2)?1:0)],&buf[i],offset[i],keys[i].n);break;
   case 4:{uint8_t *p=sla__view_parse(&buf[i],0);if(!p)return 4;uint32_t state;memcpy(&state,p,4);
     uint8_t *refs=field_ptr(p,8);if(state!=0||!refs||field_u64(p,136)!=4||p[152]!=1||field_u64(refs,0)!=8||field_u64(refs,8)!=4)return 5;
     uint64_t used=field_u64(p,144),off=field_u64(refs,16),n=field_u64(refs,24);
     if(used!=buf[i].n||off!=offset[i]||n!=keys[i].n)return 5;sum+=used+off+n;
     /* Match the application's successful view cleanup: free its
        transferred refs allocation, then the owning result, exactly once. */
     sa_mem_free(refs);sa_mem_free(p);break;}
  }
 }
 uint64_t elapsed=tick()-start;if(sum!=oracle*(uint64_t)cycles){fprintf(stderr,"typed result sum mismatch in ordinary workload %d\n",which);return 6;}
 printf("%d,%llu,%.4f\n",which,(unsigned long long)cycles*N,(double)elapsed/(cycles*N));return 0;
}
