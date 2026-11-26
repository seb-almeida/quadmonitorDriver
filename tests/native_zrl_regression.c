/* Offline strict-ZRL regression: real production validator, no hardware. */
#include "../App/Sources/CFrameEncoder/include/FrameEncoder.h"
#include "../App/Sources/CFrameEncoder/Tables.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
static uint8_t payload[1024];
static size_t used; static unsigned accumulator,pending;
static void put(unsigned value,unsigned bits) {
    for(unsigned i=bits;i>0;i--) {
        accumulator=(accumulator<<1)|((value>>(i-1))&1);pending++;
        if(pending==8) {
            assert(used+2<=sizeof(payload));payload[used++]=(uint8_t)accumulator;
            if((uint8_t)accumulator==255)payload[used++]=0;
            pending=accumulator=0;
        }
    }
}
static void symbol(const Huffman *table,unsigned value) { put(table[value].code,table[value].length); }
static size_t frame(uint8_t *out,unsigned target,unsigned start,int four_runs) {
    used=accumulator=pending=0;
    for(unsigned block=0;block<12;block++) {
        const Huffman *dc=block%3==0?ENC_DCL:ENC_DCC,*ac=block%3==0?ENC_ACL:ENC_ACC;
        symbol(dc,0);
        if(block==target) {
            for(unsigned k=1;k<start;k++) {symbol(ac,1);put(1,1);}
            for(unsigned i=0;i<(four_runs?4u:1u);i++)symbol(ac,240);
        } else symbol(ac,0);
    }
    if(pending)put(0,8-pending);
    payload[used++]=255;payload[used++]=217;
    while(used%4)payload[used++]=0;
    uint32_t word=0xd8000001u|((uint32_t)(used/4-1)<<2);
    for(unsigned i=0;i<4;i++)out[i]=(uint8_t)(word>>(8*i));
    memcpy(out+4,payload,used);size_t count=4+used,fill=128-count%128;
    const uint8_t footer[4]={255,217,255,255};
    for(size_t i=0;i<fill;i++)out[count++]=footer[i%4];out[count++]=0;
    return count;
}
int main(void) {
    uint8_t data[2048];unsigned cases=0;
    for(unsigned block=0;block<12;block++) {
        for(unsigned start=48;start<=63;start++) {
            size_t size=frame(data,block,start,0);uint16_t positions[3]={0xa55a,0xffff,0x5aa5};
            ptrdiff_t result=racer_validate_frame(data,size,32,8,1,positions+1,1);
            assert(result==(start==48?1:-1));
            assert(positions[0]==0xa55a && positions[2]==0x5aa5);
            if(start==48)assert(positions[1]==0);cases++;
        }
        size_t size=frame(data,block,1,1);uint16_t positions[3]={0xa55a,0xffff,0x5aa5};
        assert(racer_validate_frame(data,size,32,8,1,positions+1,1)==-1);
        assert(positions[0]==0xa55a && positions[2]==0x5aa5);cases++;
    }
    printf("%u native ZRL regressions passed (all 12 blocks; exact 64 accepted; 65..79 rejected)\n",cases);
    return 0;
}
