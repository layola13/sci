/* Ordinary owned Redis requests: complete replies plus an independent SysV
 * wrapper at the original six-argument, hidden-result-pointer lookup. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct { unsigned char *data; uint64_t cap,len; } Vec;
extern void *sla__store_new(void), *sla__view_parse(Vec *,uint64_t);
extern uint64_t sla__view_classify(Vec *,void *);
extern Vec *sla__view_exec(void *,uint64_t,Vec *,void *,int64_t,Vec *),*sa_vec_new(void);
extern void sa_vec_free(Vec *),sa_mem_free(void *);
uint64_t measured_probe_returns;
#ifdef COUNT_FRAME_MOVES
uint64_t measured_frame_loads,measured_frame_stores,measured_home_saves,measured_home_restores,measured_frame_blocks[256];
#endif
static void check(int found,const char *message) { if(!found) {fprintf(stderr,"fixture failed: %s\n",message);exit(2);} }
static void request(void*s,const char*op,const char*key,const char*val,const char*expected) {
    char frame[320];int len=val?snprintf(frame,sizeof frame,"*3\r\n$%zu\r\n%s\r\n$%zu\r\n%s\r\n$%zu\r\n%s\r\n",strlen(op),op,strlen(key),key,strlen(val),val):snprintf(frame,sizeof frame,"*2\r\n$%zu\r\n%s\r\n$%zu\r\n%s\r\n",strlen(op),op,strlen(key),key);
    check(len>0 && (size_t)len<sizeof frame,"frame");Vec v={(unsigned char*)frame,(uint64_t)len,(uint64_t)len};
    void *q=sla__view_parse(&v,0);check(q!=NULL,"parse");uint64_t id=sla__view_classify(&v,q);check(id>=1 && id<=4,"class");
    Vec *out=sla__view_exec(s,id,&v,q,0,sa_vec_new());check(out!=NULL && out->len==strlen(expected) && memcmp(out->data,expected,out->len)==0,"entire reply");
    sa_vec_free(out);void*refs=NULL;memcpy(&refs,(char*)q+8,sizeof refs);sa_mem_free(refs);sa_mem_free(q);
}

uint64_t owned_block_count[65536];
static void emit(const char *phase){printf("PHASE %s",phase);for(unsigned i=0;i<65536;i++)if(owned_block_count[i])printf(" %u:%llu",i,(unsigned long long)owned_block_count[i]);putchar('\n');}
int main(void){
 for(unsigned lane=0;lane<4;lane++){
  void *s=sla__store_new();check(s!=NULL,"store");const char *key=lane==0?"benchkey":lane==1?"benchcount":lane==2?"owned-normal-key-length-22":"owned-normal-key-for-32-letters-1";
  request(s,"SET",key,"10000000","+OK\r\n");memset(owned_block_count,0,sizeof owned_block_count);
  for(unsigned i=0;i<4096;i++){
    if(lane&1u){char expected[32];snprintf(expected,sizeof expected,":%u\r\n",10000001u+i);request(s,"INCR",key,NULL,expected);}
    else{request(s,"GET",key,NULL,"$8\r\n10000000\r\n");}
  }
  emit(lane==0?"GET-benchkey":lane==1?"INCR-benchcount":lane==2?"GET-longer":"INCR-longer");
 }
 puts("PASS 16384 complete normal application replies, in addition to setup");return 0;
}
