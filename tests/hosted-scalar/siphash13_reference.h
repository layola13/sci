/* Independent ordinary SipHash-1-3 value oracle for the hosted backend checks. */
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
