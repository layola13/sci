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
int main(void) {
    void *s=sla__store_new();check(s!=NULL,"store");char k[32],v[32],expect[64];int vals[64];
    request(s,"GET","not-here",NULL,"$-1\r\n");
    for(int i=0;i<64;i++) {vals[i]=1000+i;snprintf(k,sizeof k,"owned-%02d",i);snprintf(v,sizeof v,"%d",vals[i]);request(s,"SET",k,v,"+OK\r\n");}
    for(unsigned i=0;i<4096;i++){int j=(int)((i*31u+7u)%64u);snprintf(k,sizeof k,"owned-%02d",j);
        if(!(i%3u)){snprintf(expect,sizeof expect,":%d\r\n",++vals[j]);request(s,"INCR",k,NULL,expect);}
        else {snprintf(v,sizeof v,"%d",vals[j]);snprintf(expect,sizeof expect,"$%zu\r\n%s\r\n",strlen(v),v);request(s,"GET",k,NULL,expect);}
    }
    request(s,"GET","still-not-here",NULL,"$-1\r\n");check(measured_probe_returns>=4096,"observed real lookup");
    printf("PASS 4162 exact replies; %llu original probe returns preserved both sentinels and hidden output pointer\n",(unsigned long long)measured_probe_returns);
#ifdef COUNT_FRAME_MOVES
    /* Every trial keeps its normal private, random hash key. A single live
     * key then has identical ordinary hit paths whichever bucket it occupies;
     * the wrapper also compares every real label's observed hit count. */
    s=sla__store_new();check(s!=NULL,"fresh single-key store");request(s,"SET","owned-single","1000","+OK\r\n");
    measured_probe_returns=measured_frame_loads=measured_frame_stores=measured_home_saves=measured_home_restores=0;
    memset(measured_frame_blocks,0,sizeof measured_frame_blocks);int ct=1000;
    for(int i=0;i<4096;i++){if(!(i%3)) {snprintf(expect,sizeof expect,":%d\r\n",++ct);request(s,"INCR","owned-single",NULL,expect);}
        else {snprintf(v,sizeof v,"%d",ct);snprintf(expect,sizeof expect,"$%zu\r\n%s\r\n",strlen(v),v);request(s,"GET","owned-single",NULL,expect);}}
    check(measured_probe_returns==4096,"all single-key calls");
    printf("matched-machine-frame-word counts: returns=%llu loads=%llu stores=%llu save-subset=%llu restore-subset=%llu\n",(unsigned long long)measured_probe_returns,(unsigned long long)measured_frame_loads,(unsigned long long)measured_frame_stores,(unsigned long long)measured_home_saves,(unsigned long long)measured_home_restores);
    printf("control-block-hits:");for(size_t i=0;i<256;i++)printf(" %llu",(unsigned long long)measured_frame_blocks[i]);putchar('\n');
#endif
}
