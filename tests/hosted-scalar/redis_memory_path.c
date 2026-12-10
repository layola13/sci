#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
typedef struct{uint8_t *data;uint64_t cap,len;} Vec;
extern void *sla__store_new(void), *sla__view_parse(Vec*,uint64_t);
extern uint64_t sla__view_classify(Vec*,void*);
extern Vec *sla__view_exec(void*,uint64_t,Vec*,void*,int64_t,Vec*),*sa_vec_new(void);
extern void sa_vec_free(Vec*),sa_mem_free(void*);
static uint64_t value(void *p,size_t off){uint64_t v;memcpy(&v,(char*)p+off,8);return v;}
static void *field(void *p,size_t off){void *v;memcpy(&v,(char*)p+off,sizeof v);return v;}
static void drop_view(void *p){sa_mem_free(field(p,8));sa_mem_free(p);}
static uint64_t tick(void){struct timespec t;if(clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t))exit(9);return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;}
static void *parsed(Vec *in,unsigned off,size_t consumed,unsigned nrefs){
 void *v=sla__view_parse(in,off);if(!v)exit(20);
 uint32_t state;memcpy(&state,v,4);
 if(state!=0||!field(v,8)||value(v,136)!=nrefs||value(v,144)!=consumed||((uint8_t*)v)[152]!=1)exit(21);
 return v;
}
static void seed(void *store,const char *frame,const char *reply){
 size_t n=strlen(frame);Vec v={(uint8_t*)frame,n,n};void *vp=parsed(&v,0,n,6);uint64_t op=sla__view_classify(&v,vp);
 if(op!=2)exit(22);
 Vec *o=sla__view_exec(store,op,&v,vp,0,sa_vec_new());if(!o||o->len!=strlen(reply)||memcmp(o->data,reply,o->len))exit(23);
 sa_vec_free(o);drop_view(vp);
}
enum{B=16,BUF=512};
typedef struct{size_t n;unsigned char b[B*24];} Answer;
int main(int argc,char **argv){
 if(argc!=4)return 1;int incr=!strcmp(argv[1],"INCR"),full=!strcmp(argv[2],"full"),exec=!strcmp(argv[2],"exec"),parse=!strcmp(argv[2],"parse");
 if((!incr&&strcmp(argv[1],"GET"))||!(full||exec||parse))return 2;
 unsigned batches=(unsigned)strtoul(argv[3],NULL,10);if(!batches||batches>30000)return 3;
 const char *frame=incr?"*2\r\n$4\r\nINCR\r\n$10\r\nbenchcount\r\n":"*2\r\n$3\r\nGET\r\n$8\r\nbenchkey\r\n";
 size_t n=strlen(frame);unsigned char body[BUF];if(n*B>BUF)return 4;
 for(unsigned j=0;j<B;j++)memcpy(body+j*n,frame,n);Vec in={body,B*n,B*n};
 void *store=sla__store_new();if(!store)return 5;
 seed(store,"*3\r\n$3\r\nSET\r\n$8\r\nbenchkey\r\n$3\r\nabc\r\n","+OK\r\n");
 if(incr)seed(store,"*3\r\n$3\r\nSET\r\n$10\r\nbenchcount\r\n$1\r\n0\r\n","+OK\r\n");
 unsigned code=incr?3:1;void *saved[B];uint64_t classified[B];
 for(unsigned j=0;j<B;j++){saved[j]=parsed(&in,j*n,n,4);classified[j]=sla__view_classify(&in,saved[j]);if(classified[j]!=code)return 6;}
 Answer *expect=calloc(batches,sizeof *expect);if(!expect)return 7;
 for(unsigned r=0;r<batches;r++)for(unsigned j=0;j<B;j++){
   Answer *e=&expect[r];if(incr){int z=snprintf((char*)e->b+e->n,sizeof e->b-e->n,":%u\r\n",r*B+j+1);if(z<=0||(size_t)z>=sizeof e->b-e->n)return 8;e->n+=z;}
   else {memcpy(e->b+e->n,"$3\r\nabc\r\n",9);e->n+=9;}
 }
 uint64_t start=tick(),sum=0;
 for(unsigned r=0;r<batches;r++){
   Vec *out=parse?NULL:sa_vec_new();
   for(unsigned j=0;j<B;j++){
     void *v=exec?saved[j]:parsed(&in,j*n,n,4);
     uint64_t op=exec?classified[j]:sla__view_classify(&in,v);
     if(op!=code)return 10;
     if(!parse){out=sla__view_exec(store,op,&in,v,0,out);if(!out)return 11;}
     if(!exec)drop_view(v);
     sum+=op;
   }
   if(!parse){Answer *e=&expect[r];if(out->len!=e->n||!out->data||memcmp(out->data,e->b,e->n))return 12;sa_vec_free(out);}
 }
 uint64_t elapsed=tick()-start;if(sum!=(uint64_t)batches*B*code)return 13;
 for(unsigned j=0;j<B;j++)drop_view(saved[j]);free(expect);
 // One store lives for this isolated process (as in the server). No host I/O in the measured section.
 printf("%s,%s,%u,%.4f\n",argv[1],argv[2],batches*B,(double)elapsed/(batches*B));return 0;
}
