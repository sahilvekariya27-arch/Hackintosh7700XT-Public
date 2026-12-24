#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <sys/sysctl.h>
#include <stdatomic.h>
#include <time.h>
#include <unistd.h>
#include <stdint.h>
static const char *keys[]={"nvaccel_iop_ok","nvaccel_iop_gap1","nvaccel_iop_gap2","nvaccel_iop_gap3","nvaccel_iop_gap4","nvaccel_iop_copy_us_sum","nvaccel_iop_phase_us_sum","phxfb_vbl_n","phxfb_vbl_late_us_sum","phxfb_flip_waits","phxfb_flip_wait_us_sum","nvaccel_surface_gpu_waits","phxfb_flips","phxfb_flip_timeouts","nvaccel_surface_gpu_timeouts","nvaccel_iop_fail","phxfb_refresh","phxfb_flip","phxscan","nvaccel_iop_vsync","nvaccel_iop_sse"};
#define COUNT (sizeof(keys)/sizeof(keys[0]))
static int mib[COUNT][CTL_MAXNAME];
static size_t lens[COUNT];
static _Atomic int stop, failed;
static int64_t get(int i){uint64_t v=0; size_t len=8; if(sysctl(mib[i],lens[i],&v,&len,NULL,0))return -1;return v;}
static uint64_t ns(void){return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);}
static void collect(double seconds) {
    int64_t a[COUNT];uint64_t start=ns(),prior=0;
    printf("t_us,read_us");
    for(int i=0;i<COUNT;i++)printf(",%s",keys[i]);
    puts(""); int64_t last=-1;
    while(!stop && ns()-start<seconds*1e9){
        uint64_t t=ns();int64_t n=get(0);
        if(n<0){failed=1;fprintf(stderr,"present counter unavailable\n");break;}
        if(n==last){usleep(1100);continue;}
        a[0]=n;
        for(int i=1;i<COUNT;i++){
            a[i]=get(i);
            if(a[i]<0){failed=1;fprintf(stderr,"missing counter %s\n",keys[i]);stop=1;return;}
        }
        if(n!=get(0))continue;
        if(a[13]||a[14]||a[15]||a[16]!=100000||a[17]!=1||a[18]!=0){failed=1;stop=1;fprintf(stderr,"health stop\n");break;}
        printf("%llu,%llu",(unsigned long long)((t-start)/1000),(unsigned long long)((ns()-t)/1000));
        for(int i=0;i<COUNT;i++)printf(",%lld",a[i]);
        puts("");last=n;
        if(t-prior>1000000000ull){fflush(stdout);prior=t;}
        usleep(1100);
    }
    stop=1;
}
static CALayer *rect(CALayer *root, CGRect f, int hex, CGFloat r){
    CALayer *l=[CALayer layer];l.frame=f;l.cornerRadius=r;
    l.backgroundColor=[NSColor colorWithSRGBRed:(hex>>16)/255.0 green:(hex>>8&255)/255.0 blue:(hex&255)/255.0 alpha:1].CGColor;
    [root addSublayer:l];return l;
}
int main(int argc,char**argv) { @autoreleasepool {
    double dur=argc>1?atof(argv[1]):25; if(dur<3||dur>70)return 1;
    for(int i=0;i<COUNT;i++){
        char key[128];snprintf(key,sizeof key,"debug.%s",keys[i]);
        lens[i]=CTL_MAXNAME;if(sysctlnametomib(key,mib[i],&lens[i])){perror(keys[i]);return 3;}
    }
    [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
    NSRect f=NSScreen.mainScreen.visibleFrame;
    NSPanel *w=[[NSPanel alloc] initWithContentRect:NSMakeRect(f.origin.x+40,f.origin.y+45,570,144) styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    w.hidesOnDeactivate=NO;w.ignoresMouseEvents=YES;w.level=NSFloatingWindowLevel;w.animationBehavior=NSWindowAnimationBehaviorNone; w.backgroundColor=NSColor.clearColor;w.opaque=NO;w.releasedWhenClosed=NO;
    [CATransaction begin];[CATransaction setDisableActions:YES];w.contentView.wantsLayer=YES;
    CALayer *root=rect(w.contentView.layer,w.contentView.bounds,0x10202e,18); root.masksToBounds=YES;
    CATextLayer *l=[CATextLayer layer]; l.string=@"Display timing test     ·     Closes automatically";l.font=(__bridge CFTypeRef)[NSFont systemFontOfSize:15 weight:NSFontWeightMedium];l.fontSize=15;l.frame=CGRectMake(23,101,510,26);l.contentsScale=NSScreen.mainScreen.backingScaleFactor;l.foregroundColor=NSColor.whiteColor.CGColor;[root addSublayer:l];
    CALayer *track=rect(root,CGRectMake(0,13,1710,80),0x10202e,0);
    int colors[]={0x44677a,0x285262,0x276766,0x326786,0x395973};
    for(int i=0;i<15;i++){CALayer *tile=rect(track,CGRectMake(8+i*114,3,100,74),colors[i%5],12);rect(tile,CGRectMake(10,41,22,22),0xbbe4da,11);rect(tile,CGRectMake(10,22,60+i%5*4,5),0xc1dbed,2);rect(tile,CGRectMake(10,10,40,4),0x79a6b2,2);}
    CABasicAnimation *anim=[CABasicAnimation animationWithKeyPath:@"position.x"];anim.fromValue=@(track.position.x);anim.toValue=@(track.position.x-570);anim.duration=1.425;anim.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];anim.repeatCount=HUGE_VALF;
    [track addAnimation:anim forKey:@"scroll"];[CATransaction commit];[w orderFrontRegardless];[CATransaction flush];
    dispatch_group_t g=dispatch_group_create();
    dispatch_group_async(g,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{collect(dur);});
    uint64_t end=ns()+(dur+1)*1e9;
    while(!stop && ns()<end) @autoreleasepool { NSEvent *e=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.04] inMode:NSDefaultRunLoopMode dequeue:YES];if(e)[NSApp sendEvent:e]; }
    [w orderOut:nil];
    if(!stop)failed=1;
    stop=1;
    if(dispatch_group_wait(g,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC)))failed=1;
    [w close];return failed?4:0;
}}
