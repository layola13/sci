/* Fixed-count ordinary 32-byte localhost GET. No cutoff: close only after
 * the complete expected response, including the last on each connection. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
enum {THREADS=2,SLOTS=25};
struct state {int fd,used,connecting,sent,done; size_t have; uint64_t start; char buf[2048];};
static int port,limit,churn,client_cpu[2];static char wanted[32],request[270];static size_t reqn;
static pthread_barrier_t gate;
struct worker {int id,opened;uint64_t *lat,first,end;};
static void ck(int ok,const char*m){if(!ok){fprintf(stderr,"%s (errno %d)\n",m,errno);exit(2);}}
static uint64_t now(void){struct timespec t;ck(clock_gettime(CLOCK_MONOTONIC,&t)==0,"clock");return (uint64_t)t.tv_sec*1000000000u+t.tv_nsec;}
static int num(const char*s,int l,int h){char *e;long v=strtol(s,&e,10);ck(*s&&!*e&&v>=l&&v<=h,"bounded argument");return(int)v;}
static int cmp(const void*a,const void*b){uint64_t x=*(const uint64_t*)a,y=*(const uint64_t*)b;return(x>y)-(x<y);}
static void begin(struct state*s,struct worker*w){
 s->start=now();s->have=0;s->sent=0;s->connecting=0;
 if(s->fd>=0)return;
 s->fd=socket(AF_INET,SOCK_STREAM|SOCK_NONBLOCK,0);ck(s->fd>=0,"socket");int yes=1;
 ck(setsockopt(s->fd,IPPROTO_TCP,TCP_NODELAY,&yes,sizeof yes)==0,"TCP_NODELAY");
 struct sockaddr_in a={.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK),.sin_port=htons((uint16_t)port)};
 int k=connect(s->fd,(struct sockaddr*)&a,sizeof a);
 if(k!=0){ck(errno==EINPROGRESS,"loopback connect");s->connecting=1;}
 w->opened++;
}
static int complete(struct state*s){
 if(s->have<12)return 0;
 char *end=memmem(s->buf,s->have,"\r\n\r\n",4);if(!end)return 0;
 size_t header=(size_t)(end-s->buf)+4;ck(s->have<=header+sizeof wanted,"one response only");
 if(s->have!=header+sizeof wanted)return 0;
 ck(!memcmp(s->buf,"HTTP/1.1 200",12)||!memcmp(s->buf,"HTTP/1.0 200",12),"HTTP success");
 char *p=memchr(s->buf,'\n',header);ck(p!=NULL,"complete status line");p++;int sizes=0;
 while(p<end){char *z=memmem(p,(size_t)(end-p)+2,"\r\n",2);ck(z!=NULL,"complete header line");
   if(z-p>=15&&!strncasecmp(p,"Content-Length:",15)){char*q=p+15;while(q<z&&(*q==' '||*q=='\t'))q++;ck(z-q==2&&q[0]=='3'&&q[1]=='2',"exact content length");sizes++;}
   p=z+2;
 }
 ck(sizes==1&&!memcmp(s->buf+header,wanted,sizeof wanted),"exact fixture body");return 1;
}
static void*run(void*arg){
 struct worker*w=arg;cpu_set_t cs;CPU_ZERO(&cs);CPU_SET(client_cpu[w->id],&cs);ck(pthread_setaffinity_np(pthread_self(),sizeof cs,&cs)==0,"thread affinity");
 struct state ss[SLOTS]={0};struct pollfd pf[SLOTS];for(int i=0;i<SLOTS;i++)ss[i].fd=-1;
 int barrier=pthread_barrier_wait(&gate);ck(barrier==0||barrier==PTHREAD_BARRIER_SERIAL_THREAD,"start");
 w->first=now();for(int i=0;i<SLOTS;i++)begin(&ss[i],w);
 for(int total=0;total<limit*SLOTS;){
  for(int i=0;i<SLOTS;i++){struct state*s=&ss[i];pf[i]=(struct pollfd){s->done==limit?-1:s->fd,s->connecting||s->sent<(int)reqn?POLLOUT:POLLIN,0};}
  int n;do n=poll(pf,SLOTS,5000);while(n<0&&errno==EINTR);ck(n>0,"ordinary reply timeout");
  for(int i=0;i<SLOTS;i++){
   if(!pf[i].revents)continue;
   struct state*s=&ss[i];ck(!(pf[i].revents&(POLLERR|POLLNVAL)),"ordinary I/O error");
   if(s->connecting){socklen_t z=sizeof n;int e=0;ck(getsockopt(s->fd,SOL_SOCKET,SO_ERROR,&e,&z)==0&&e==0,"connect completion");s->connecting=0;}
   if(s->sent<(int)reqn){ssize_t k=send(s->fd,request+s->sent,reqn-(size_t)s->sent,MSG_NOSIGNAL);
    if(k<0&&(errno==EAGAIN||errno==EWOULDBLOCK||errno==EINTR)){continue;}
    ck(k>0,"send GET");s->sent+=(int)k;continue;}
   ck(s->have<sizeof s->buf,"ordinary response size");ssize_t k=recv(s->fd,s->buf+s->have,sizeof s->buf-s->have,0);
   if(k<0&&(errno==EAGAIN||errno==EWOULDBLOCK||errno==EINTR)){continue;}
   ck(k>0,"nonempty complete response");s->have+=(size_t)k;uint64_t finish=now();if(!complete(s))continue;
   w->lat[(size_t)i*limit+s->done]=finish-s->start;s->done++;total++;
   if(churn||s->done==limit){ck(close(s->fd)==0,"close completed connection");s->fd=-1;}
   if(s->done<limit)begin(s,w);
  }
 }
 w->end=now();return NULL;
}
int main(int argc,char**argv){
 ck(argc==8,"usage: port keepalive|churn requests body32 marker cpu-a cpu-b");port=num(argv[1],1,65535);
 churn=!strcmp(argv[2],"churn");ck(churn||!strcmp(argv[2],"keepalive"),"connections");int n=num(argv[3],50,2000000);ck(n%(THREADS*SLOTS)==0,"equal connections");limit=n/(THREADS*SLOTS);
 FILE*f=fopen(argv[4],"rb");ck(f!=NULL,"owned body");ck(fread(wanted,1,32,f)==32&&fgetc(f)==EOF,"32-byte fixture");fclose(f);
 ck(!strcmp(argv[5],"timed")||!strcmp(argv[5],"warm"),"marker");client_cpu[0]=num(argv[6],0,CPU_SETSIZE-1);client_cpu[1]=num(argv[7],0,CPU_SETSIZE-1);ck(client_cpu[0]!=client_cpu[1],"disjoint clients");
 int b=snprintf(request,sizeof request,"GET /hello.txt HTTP/1.1\r\nHost: 127.0.0.1\r\nUser-Agent: owned-%s\r\nConnection: %s\r\n\r\n",argv[5],churn?"close":"keep-alive");ck(b>0&&(size_t)b<sizeof request,"fixed request");reqn=(size_t)b;
 uint64_t*lat=calloc((size_t)n,sizeof *lat);ck(lat!=NULL,"latency samples");pthread_t ids[THREADS];struct worker w[THREADS]={0};ck(!pthread_barrier_init(&gate,NULL,THREADS),"barrier");
 for(int i=0;i<THREADS;i++){w[i].id=i;w[i].lat=lat+(size_t)i*(n/THREADS);ck(!pthread_create(&ids[i],NULL,run,&w[i]),"worker");}
 for(int i=0;i<THREADS;i++)ck(!pthread_join(ids[i],NULL),"join");
 uint64_t a=w[0].first<w[1].first?w[0].first:w[1].first,z=w[0].end>w[1].end?w[0].end:w[1].end;ck(z>a,"active duration");
 int opened=w[0].opened+w[1].opened;ck(opened==(churn?n:SLOTS*THREADS),"socket count");
 qsort(lat,(size_t)n,sizeof*lat,cmp);printf("%d,%d,%llu,%llu,%llu,%llu\n",n,opened,(unsigned long long)(z-a),(unsigned long long)lat[(n*50+99)/100-1],(unsigned long long)lat[(n*95+99)/100-1],(unsigned long long)lat[(n*99+99)/100-1]);free(lat);return 0;
}
