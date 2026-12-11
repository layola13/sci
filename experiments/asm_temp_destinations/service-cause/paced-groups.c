/* Circuit limited to 50 persistent localhost sockets. Each latency ends only
 * after the client has received the complete normal RESP frame. P16 command
 * clocks begin with that connection's pipeline send. No external target. */
#define _POSIX_C_SOURCE 200809L
#include <arpa/inet.h>
#include <errno.h>
#include <inttypes.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
enum {N=50,P=16,W=800,REPLY=11,WARM=8,SEED=10000000};
static int fd[N],previous[N];static uint64_t ns(void){struct timespec t;if(clock_gettime(CLOCK_MONOTONIC,&t))abort();return (uint64_t)t.tv_sec*1000000000+t.tv_nsec;}
static void ck(int ok,const char*s){if(!ok){fprintf(stderr,"%s errno=%d\n",s,errno);exit(2);}}
static int number(const char*s,int lo,int hi){char*e;long x=strtol(s,&e,10);ck(*s && !*e && x>=lo && x<=hi,"argument");return (int)x;}
static int cmp(const void*a,const void*b){uint64_t x=*(const uint64_t*)a,y=*(const uint64_t*)b;return(x>y)-(x<y);}
static int sendall(int s,const char*b,size_t len){while(len){ssize_t n=send(s,b,len,MSG_NOSIGNAL);if(n<0&&errno==EINTR)continue;if(n<=0)return 0;b+=n;len-=(size_t)n;}return 1;}
static void until(uint64_t u){struct timespec t={(time_t)(u/1000000000),(long)(u%1000000000)};int e;do e=clock_nanosleep(CLOCK_MONOTONIC,TIMER_ABSTIME,&t,NULL);while(e==EINTR);ck(!e,"sleep");}
typedef struct {uint64_t sock,poll,done;} Frame;
typedef struct {uint64_t due,prev,start,sent,end;} Wave;
static int fan=N,runW=W,grp=0; static Frame *measured_frame; static Wave *measured_wave; static unsigned lane;
static void meet(const char *stage){puts(stage);fflush(stdout);char b[16];ck(fgets(b,sizeof b,stdin)!=NULL && !strcmp(b,"GO\n"),"timing gate");}
static void wave(const char*frame,size_t bytes,int incr,int base,uint64_t*lat){
    unsigned char seen[W]={0};char buf[N][P*REPLY];size_t have[N]={0};uint64_t start[N];struct pollfd pf[N];int finished=0;
    for(int i=0;i<fan;i++){pf[i]=(struct pollfd){fd[grp+i],POLLIN,0};start[i]=ns();if(lat&&i==0)measured_wave[lane].start=start[i];ck(sendall(fd[grp+i],frame,bytes),"submit");}
    if(lat)measured_wave[lane].sent=ns();while(finished<fan){int e;do e=poll(pf,fan,3000);while(e<0&&errno==EINTR);ck(e>0,"response timeout");uint64_t poll_time=ns();
        for(int i=0;i<fan;i++){
            if(!pf[i].revents)continue;
            ck((pf[i].revents&POLLIN)!=0 && !(pf[i].revents&(POLLERR|POLLNVAL)),"readable");size_t before=have[i];
            ssize_t n=recv(fd[grp+i],buf[i]+before,sizeof buf[i]-before,0);if(n<0&&errno==EINTR)continue;
            ck(n>0,"complete response");uint64_t completion=ns();have[i]+=(size_t)n;
            for(size_t j=before/REPLY;j<have[i]/REPLY;j++){
                const char*b=buf[i]+j*REPLY;
                if(!incr){ck(!memcmp(b,"$5\r\nabcde\r\n",REPLY),"entire GET");}
                else {ck(b[0]==':'&&b[9]=='\r'&&b[10]=='\n',"integer frame end");int k=0;
                    for(int z=1;z<=8;z++){ck(b[z]>='0'&&b[z]<='9',"integer");k=k*10+b[z]-'0';}
                    ck(k>base&&k<=base+runW&&k>previous[grp+i],"range/order");ck(seen[k-base-1]++==0,"unique");previous[grp+i]=k;}
                if(lat){size_t a=(size_t)i*P+j;lat[a]=completion-start[i];measured_frame[(size_t)lane*(size_t)runW+a]=(Frame){start[i],poll_time,completion};}
            }
            if(have[i]==sizeof buf[i]){pf[i].fd=-1;finished++;}
        }
    }
}
static uint64_t metric(size_t i,unsigned m){Frame*f=&measured_frame[i]; Wave*w=&measured_wave[i/(size_t)runW];uint64_t eligible=w->due>w->prev?w->due:w->prev;switch(m){
 case 0:return f->done-f->sock;case 1:return f->done-w->due;case 2:return eligible-w->due;case 3:return w->start-eligible;case 4:return f->sock-w->start;case 5:return f->poll-f->sock;case 6:return f->done-f->poll;
 default:abort();}}
static size_t quant(size_t n,size_t p){return (n*p+999)/1000-1;}
static const char *labels[]={"full","due_to_full","prior_wave","wake","fanout","send_to_poll","poll_to_recv"};
static void finish_data(int count,uint64_t elapsed){
 size_t n=(size_t)count;uint64_t*q=malloc(n*sizeof*q);ck(q!=NULL,"quantile buffer");
 uint64_t thresholds[2]={0};for(unsigned m=0;m<7;m++){for(size_t i=0;i<n;i++)q[i]=metric(i,m);qsort(q,n,sizeof*q,cmp);
 printf("Q,%s,%"PRIu64",%"PRIu64",%"PRIu64",%"PRIu64"\n",labels[m],q[quant(n,500)],q[quant(n,950)],q[quant(n,990)],q[quant(n,999)]);if(m<2)thresholds[m]=q[quant(n,990)];}
 for(unsigned t=0;t<2;t++){size_t ct=0;uint64_t sums[7]={0};for(size_t i=0;i<n;i++)if(metric(i,t)>=thresholds[t]){ct++;for(unsigned m=0;m<7;m++)sums[m]+=metric(i,m);}
 printf("TAIL,%s,%zu",labels[t],ct);for(unsigned m=0;m<7;m++)printf(",%"PRIu64,sums[m]);putchar('\n');}
 for(size_t i=0;i<n/(size_t)runW;i++){Wave*w=&measured_wave[i];printf("W,%zu,%"PRIu64",%"PRIu64",%"PRIu64",%"PRIu64"\n",i,w->prev>w->due?w->prev-w->due:0,w->start-w->due,w->sent-w->start,w->end-w->due);}
 printf("COUNTS,%zu,%d,%"PRIu64"\n",n,WARM*W,elapsed);free(q);
}
int main(int argc,char**argv){
    ck(argc==5,"arguments: port GET|INCR n target-rps");int port=number(argv[1],1,65535),incr=!strcmp(argv[2],"INCR");ck(incr||!strcmp(argv[2],"GET"),"verb");
    int n=number(argv[3],3200,1600000),rate=number(argv[4],20000,500000);ck(n%W==0,"whole waves");uint64_t*lat=calloc((size_t)n,sizeof *lat);ck(lat!=NULL,"sample storage");
    const char*req=incr?"*2\r\n$4\r\nINCR\r\n$10\r\nbenchcount\r\n":"*2\r\n$3\r\nGET\r\n$11\r\nbenchkeypad\r\n";size_t len=strlen(req);ck(len==31,"equal wire");char batch[31*P];
    for(int j=0;j<P;j++)memcpy(batch+j*31,req,31);
    struct sockaddr_in dest={.sin_family=AF_INET,.sin_addr={.s_addr=htonl(INADDR_LOOPBACK)},.sin_port=htons((uint16_t)port)};
    for(int i=0;i<N;i++){int yes=1;fd[i]=socket(AF_INET,SOCK_STREAM,0);ck(fd[i]>=0,"socket");ck(!setsockopt(fd[i],IPPROTO_TCP,TCP_NODELAY,&yes,sizeof yes),"nodelay");ck(!connect(fd[i],(struct sockaddr*)&dest,sizeof dest),"connect");previous[i]=SEED;}
    measured_frame=calloc((size_t)n,sizeof*measured_frame);int target_fan=number(getenv("DIAG_FAN")?getenv("DIAG_FAN"):"50",10,50);ck(target_fan==10||target_fan==50,"bounded group");measured_wave=calloc((size_t)n/((size_t)target_fan*P),sizeof*measured_wave);ck(measured_frame&&measured_wave,"diagnostic storage");
 for(size_t b=0;b<(size_t)n*sizeof*measured_frame;b+=4096)((volatile unsigned char*)measured_frame)[b]=0;
 for(size_t b=0;b<(size_t)n*sizeof*lat;b+=4096)((volatile unsigned char*)lat)[b]=0;
 for(int f=0;f<WARM;f++)wave(batch,sizeof batch,incr,SEED+f*W,NULL);
    fan=target_fan;runW=fan*P;meet("READY");uint64_t first=ns(),prev=first;
    for(int k=0;k<n/runW;k++){lane=(unsigned)k;grp=(k*fan)%N;uint64_t due=first+(uint64_t)k*runW*1000000000/rate;measured_wave[lane].due=due;measured_wave[lane].prev=prev;until(due);
     wave(batch,sizeof batch,incr,SEED+WARM*W+k*runW,lat+k*runW);prev=ns();measured_wave[lane].end=prev;}
    uint64_t elapsed=prev-first;meet("STOP");
    for(size_t i=0;i<(size_t)n;i++){Frame*f=&measured_frame[i];Wave*w=&measured_wave[i/(size_t)runW];ck(w->start>=w->prev&&w->start>=w->due&&f->sock>=w->start&&f->poll>=f->sock&&f->done>=f->poll,"monotonic");ck(metric(i,0)==metric(i,5)+metric(i,6)&&metric(i,1)==metric(i,0)+metric(i,2)+metric(i,3)+metric(i,4),"sample telescope");}
    finish_data(n,elapsed);free(measured_frame);free(measured_wave);
    for(int i=0;i<N;i++){close(fd[i]);}
    free(lat);return 0;
}
