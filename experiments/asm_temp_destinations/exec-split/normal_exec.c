/* Offline normal Redis fixture. Only the two pinned application object families are linked. */
#define _POSIX_C_SOURCE 200809L
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
typedef struct {unsigned char*data;uint64_t cap,len;} Vec;
typedef struct {void*(*store)(void);void*(*parse)(Vec*,uint64_t);uint64_t(*op)(Vec*,void*);Vec*(*exec)(void*,uint64_t,Vec*,void*,int64_t,Vec*);Vec*(*newvec)(void);void(*dropvec)(Vec*);} Api;
#define DECL(p) extern void *p##sla__store_new(void),*p##sla__view_parse(Vec*,uint64_t);extern uint64_t p##sla__view_classify(Vec*,void*);extern Vec *p##sla__view_exec(void*,uint64_t,Vec*,void*,int64_t,Vec*),*p##sa_vec_new(void);extern void p##sa_vec_free(Vec*);
DECL(sadiag_a_) DECL(sadiag_l_)
#define API(p) {p##sla__store_new,p##sla__view_parse,p##sla__view_classify,p##sla__view_exec,p##sa_vec_new,p##sa_vec_free}
static const Api apis[2]={API(sadiag_a_),API(sadiag_l_)};
extern void sa_mem_free(void*);
enum {MAXK=128,B=16,BUFS=100};
typedef struct {char key[16],val[53],frame[BUFS];Vec wire;void*vp;int64_t counter;} Key;
typedef struct {size_t len;unsigned char bytes[B*72];} Reply;
static void ok(int c,const char*what){if(!c){fprintf(stderr,"ordinary fixture: %s\n",what);exit(3);}}
static void drop(void*v){void*r=NULL;memcpy(&r,(unsigned char*)v+8,sizeof r);sa_mem_free(r);sa_mem_free(v);}
static uint64_t ns(void){struct timespec t;ok(clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t)==0,"thread CPU clock");return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;}
static void checked(const Api*a,void*st,const char*frame,uint64_t cmd,const char*want){
 Vec w={(unsigned char*)(uintptr_t)frame,strlen(frame),strlen(frame)};void*p=a->parse(&w,0);ok(p!=NULL&&a->op(&w,p)==cmd,"parse/classify");
 Vec*o=a->exec(st,cmd,&w,p,0,a->newvec());ok(o&&o->len==strlen(want)&&!memcmp(o->data,want,o->len),"full setup/readback frame");
 a->dropvec(o);drop(p);
}
static void getvalue(const Api*a,void*st,const char*key,const char*value){char f[120],out[100];
 int n=snprintf(f,sizeof f,"*2\r\n$3\r\nGET\r\n$%zu\r\n%s\r\n",strlen(key),key);
 int z=snprintf(out,sizeof out,"$%zu\r\n%s\r\n",strlen(value),value);ok(n>0&&n<(int)sizeof f&&z>0&&z<(int)sizeof out,"readback sizing");checked(a,st,f,1,out);}
int main(int argc,char**argv){
 if(argc!=5)return 1;
 int engine=!strcmp(argv[1],"L"),incr=!strcmp(argv[2],"INCR"),multi=!strcmp(argv[3],"mixed128");
 if((!engine&&strcmp(argv[1],"A"))||(!incr&&strcmp(argv[2],"GET"))||(!multi&&strcmp(argv[3],"matched")))return 1;
 char*end=NULL;long count=strtol(argv[4],&end,10);if(*end||count<128||count>1048576||count%128)return 1;
 int nk=multi?MAXK:1;Key keys[MAXK]={0};const Api*a=&apis[engine];void*st=a->store();ok(st!=NULL,"store");const unsigned cmd=incr?3:1;
 unsigned histogram[23]={0};
 static const int64_t seeds[]={0,900,10000000,INT64_C(10000000000),-500000,-INT64_C(10000000000),9,12000};
 static const unsigned lengths[]={1,5,16,48};
 for(int i=0;i<nk;i++){
  Key*k=&keys[i];if(multi)snprintf(k->key,sizeof k->key,incr?"c%09d":"g%010d",i);else strcpy(k->key,incr?"benchcount":"benchkeypad");
  k->counter=multi?seeds[i%8]:10000000;
  if(incr)snprintf(k->val,sizeof k->val,"%"PRId64,k->counter);else if(!multi)strcpy(k->val,"abcde");
  else {unsigned n=lengths[i%4];for(unsigned j=0;j<n;j++)k->val[j]=(char)('a'+(i+j)%26);k->val[n]=0;}
  char sw[200];int n=snprintf(sw,sizeof sw,"*3\r\n$3\r\nSET\r\n$%zu\r\n%s\r\n$%zu\r\n%s\r\n",strlen(k->key),k->key,strlen(k->val),k->val);
  ok(n>0&&n<(int)sizeof sw,"setup sizing");checked(a,st,sw,2,"+OK\r\n");getvalue(a,st,k->key,k->val);
  n=snprintf(k->frame,sizeof k->frame,"*2\r\n$%zu\r\n%s\r\n$%zu\r\n%s\r\n",incr?(size_t)4:(size_t)3,incr?"INCR":"GET",strlen(k->key),k->key);
  ok(n==31,"same input frame length");k->wire=(Vec){(unsigned char*)k->frame,(unsigned)n,(unsigned)n};k->vp=a->parse(&k->wire,0);ok(k->vp&&a->op(&k->wire,k->vp)==cmd,"preparsed actual frame");
 }
 Reply*expected=calloc((size_t)count/B,sizeof *expected);ok(expected!=NULL,"expected replies");
 for(long i=0;i<count;i++){
  int k=multi?(int)((i*73+17)%MAXK):0;Key*z=&keys[k];Reply*r=&expected[i/B];size_t left=sizeof r->bytes-r->len;int n;
  if(incr){int64_t x=++z->counter;n=snprintf((char*)r->bytes+r->len,left,":%"PRId64"\r\n",x);ok(n>=4&&n-3<23,"integer width");histogram[n-3]++;}
  else {n=snprintf((char*)r->bytes+r->len,left,"$%zu\r\n%s\r\n",strlen(z->val),z->val);}
  ok(n>0&&(size_t)n<left,"expected buffer");r->len+=(unsigned)n;
 }
 uint64_t start=ns();for(long i=0;i<count;i+=B){Vec*out=a->newvec();ok(out!=NULL,"reply allocation");
  for(long j=0;j<B;j++){int k=multi?(int)(((i+j)*73+17)%MAXK):0;Key*z=&keys[k];out=a->exec(st,cmd,&z->wire,z->vp,0,out);ok(out!=NULL,"command");}
  Reply*r=&expected[i/B];ok(out->data&&out->len==r->len&&!memcmp(out->data,r->bytes,r->len),"whole P16 reply bytes");a->dropvec(out);}
 uint64_t elapsed=ns()-start;
 for(int k=0;k<nk;k++){char f[64];if(incr)snprintf(f,sizeof f,"%"PRId64,keys[k].counter);else strcpy(f,keys[k].val);getvalue(a,st,keys[k].key,f);drop(keys[k].vp);}
 printf("%s,%s,%s,%ld,%"PRIu64",%d",argv[1],argv[2],argv[3],count,elapsed,nk);
 for(int i=1;i<23;i++){if(histogram[i])printf(",%d:%u",i,histogram[i]);}putchar('\n');free(expected);return 0;
}
