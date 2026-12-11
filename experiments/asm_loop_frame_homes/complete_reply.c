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
static void wave(const char*frame,size_t bytes,int incr,int base,uint64_t*lat){
    unsigned char seen[W]={0};char buf[N][P*REPLY];size_t have[N]={0};uint64_t start[N];struct pollfd pf[N];int finished=0;
    for(int i=0;i<N;i++){pf[i]=(struct pollfd){fd[i],POLLIN,0};start[i]=ns();ck(sendall(fd[i],frame,bytes),"submit");}
    while(finished<N){int e;do e=poll(pf,N,3000);while(e<0&&errno==EINTR);ck(e>0,"response timeout");
        for(int i=0;i<N;i++){
            if(!pf[i].revents)continue;
            ck((pf[i].revents&POLLIN)!=0 && !(pf[i].revents&(POLLERR|POLLNVAL)),"readable");size_t before=have[i];
            ssize_t n=recv(fd[i],buf[i]+before,sizeof buf[i]-before,0);if(n<0&&errno==EINTR)continue;
            ck(n>0,"complete response");uint64_t completion=ns();have[i]+=(size_t)n;
            for(size_t j=before/REPLY;j<have[i]/REPLY;j++){
                const char*b=buf[i]+j*REPLY;
                if(!incr){ck(!memcmp(b,"$5\r\nabcde\r\n",REPLY),"entire GET");}
                else {ck(b[0]==':'&&b[9]=='\r'&&b[10]=='\n',"integer frame end");int k=0;
                    for(int z=1;z<=8;z++){ck(b[z]>='0'&&b[z]<='9',"integer");k=k*10+b[z]-'0';}
                    ck(k>base&&k<=base+W&&k>previous[i],"range/order");ck(seen[k-base-1]++==0,"unique");previous[i]=k;}
                if(lat)lat[i*P+j]=completion-start[i];
            }
            if(have[i]==sizeof buf[i]){pf[i].fd=-1;finished++;}
        }
    }
}
int main(int argc,char**argv){
    ck(argc==5,"arguments: port GET|INCR n target-rps");int port=number(argv[1],1,65535),incr=!strcmp(argv[2],"INCR");ck(incr||!strcmp(argv[2],"GET"),"verb");
    int n=number(argv[3],3200,1600000),rate=number(argv[4],20000,500000);ck(n%W==0,"whole waves");uint64_t*lat=calloc((size_t)n,sizeof *lat);ck(lat!=NULL,"sample storage");
    const char*req=incr?"*2\r\n$4\r\nINCR\r\n$10\r\nbenchcount\r\n":"*2\r\n$3\r\nGET\r\n$11\r\nbenchkeypad\r\n";size_t len=strlen(req);ck(len==31,"equal wire");char batch[31*P];
    for(int j=0;j<P;j++)memcpy(batch+j*31,req,31);
    struct sockaddr_in dest={.sin_family=AF_INET,.sin_addr={.s_addr=htonl(INADDR_LOOPBACK)},.sin_port=htons((uint16_t)port)};
    for(int i=0;i<N;i++){int yes=1;fd[i]=socket(AF_INET,SOCK_STREAM,0);ck(fd[i]>=0,"socket");ck(!setsockopt(fd[i],IPPROTO_TCP,TCP_NODELAY,&yes,sizeof yes),"nodelay");ck(!connect(fd[i],(struct sockaddr*)&dest,sizeof dest),"connect");previous[i]=SEED;}
    for(int f=0;f<WARM;f++)wave(batch,sizeof batch,incr,SEED+f*W,NULL);
    uint64_t first=ns();for(int k=0;k<n/W;k++){until(first+(uint64_t)k*W*1000000000/rate);wave(batch,sizeof batch,incr,SEED+(WARM+k)*W,lat+k*W);}uint64_t finish=ns();qsort(lat,(size_t)n,sizeof*lat,cmp);
    printf("%d,%d,%"PRIu64",%"PRIu64",%"PRIu64",%"PRIu64"\n",n,WARM*W,finish-first,lat[(n*50+99)/100-1],lat[(n*95+99)/100-1],lat[(n*99+99)/100-1]);
    for(int i=0;i<N;i++){close(fd[i]);}
    free(lat);return 0;
}
