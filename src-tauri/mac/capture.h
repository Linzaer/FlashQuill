#import "localization.h"
// Device restarts keep the Rust session, recognizer state, clock and target.
// Only the main thread changes route state. A generation also excludes
// callbacks from a disposed queue belonging to the same dictation.
static _Atomic uint64_t audioGeneration;
static _Atomic BOOL receivedAudio;
static NSString *activeInput;
static BOOL followsDefault, awaitingRecovery;
static NSUInteger recoveryCount;
static double routeStarted;

static BOOL currentInput(uint64_t uid, uint64_t generation) {
    return uid && atomic_load(&capturing)==uid && atomic_load(&audioGeneration)==generation;
}

static void openInput(uint64_t uid, NSString *device, double delay);

static void recoverInput(uint64_t uid, uint64_t generation) {
    if (!currentInput(uid,generation) || !recording()) return;
    if (recoveryCount>=2) {
        if (atomic_load(&receivedAudio)) {
            handleAction(Stop);
            hudMessage(FQL(@"麦克风中断，正在整理已录内容"),2);
        } else fail(uid,FQL(@"无法连接麦克风，请检查输入设备"));
        return;
    }
    recoveryCount++;
    awaitingRecovery=YES;
    hudMicrophone(FQL(@"正在重连"));
    // Do not persist a fallback as the user's preferred microphone.
    openInput(uid,@"",recoveryCount==1 ? .08 : .35);
}

static void inputsChanged(void) {
    [settings refreshDevice];
    uint64_t uid=atomic_load(&capturing);
    if (!uid || !activeInput.length || !recording() || awaitingRecovery) return;
    if (followsDefault ? ![activeInput isEqual:systemInputUID()] : !inputAvailable(activeInput))
        recoverInput(uid,atomic_load(&audioGeneration));
}

static void openInput(uint64_t uid, NSString *device, double delay) {
    uint64_t generation=atomic_fetch_add(&audioGeneration,1)+1;
    followsDefault=!device.length;
    activeInput=followsDefault ? systemInputUID() : device;
    routeStarted=lastFrame=now()+delay;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),deviceQueue,^{
        if (!currentInput(uid,generation)) return;
        closeDevice();
        if (!currentInput(uid,generation)) return;
        AudioStreamBasicDescription format={
            .mSampleRate=16000, .mFormatID=kAudioFormatLinearPCM,
            .mFormatFlags=kAudioFormatFlagsNativeFloatPacked,
            .mBytesPerPacket=4, .mFramesPerPacket=1, .mBytesPerFrame=4,
            .mChannelsPerFrame=1, .mBitsPerChannel=32,
        };
        OSStatus err=AudioQueueNewInputWithDispatchQueue(&input,&format,0,captureQueue,
            ^(AudioQueueRef queue, AudioQueueBufferRef b, const AudioTimeStamp *ts,
              UInt32 count, const AudioStreamPacketDescription *descs) {
                if (!currentInput(uid,generation)) return;
                size_t n=b->mAudioDataByteSize/sizeof(float);
                float *x=b->mAudioData;
                double power=0;
                for (size_t i=0;i<n;i++) power+=x[i]*x[i];
                if (n && !session_audio(uid,x,n)) {
                    dispatch_async(dispatch_get_main_queue(),^{
                        if (currentInput(uid,generation)) fail(uid,FQL(@"识别队列不可用，请重试"));
                    });
                    return;
                }
                if (n) atomic_store(&receivedAudio,YES);
                if (AudioQueueEnqueueBuffer(queue,b,0,NULL)) {
                    dispatch_async(dispatch_get_main_queue(),^{ recoverInput(uid,generation); });
                    return;
                }
                if (!n) return; // transient empty packet, watchdog checks for a stall
                uint64_t level=atomic_fetch_add(&levelSequence,1)+1;
                dispatch_async(dispatch_get_main_queue(),^{
                    if (!currentInput(uid,generation) || level!=atomic_load(&levelSequence)) return;
                    lastFrame=now();
                    if (awaitingRecovery) {
                        awaitingRecovery=NO;
                        activeInput=systemInputUID();
                        hudMicrophone(FQL(@"已用系统麦克风"));
                    }
                    if (lastFrame-routeStarted>=3) recoveryCount=0;
                    hudUpdate(sqrt(power/n),lastFrame-started,state()==Latched);
                });
            });
        if (!err) err=assignInput(input,device);
        for (int i=0;i<6 && !err;i++) {
            AudioQueueBufferRef buffer=NULL;
            err=AudioQueueAllocateBuffer(input,320*sizeof(float),&buffer);
            if (!err) err=AudioQueueEnqueueBuffer(input,buffer,0,NULL);
        }
        if (!err && currentInput(uid,generation)) err=AudioQueueStart(input,NULL);
        if (err || !currentInput(uid,generation)) {
            closeDevice();
            if (err) dispatch_async(dispatch_get_main_queue(),^{ recoverInput(uid,generation); });
        }
    });
}

static void startAudio(uint64_t uid) {
    started=now();
    recoveryCount=0;
    awaitingRecovery=NO;
    atomic_store(&receivedAudio,NO);
    atomic_store(&capturing,uid);
    openInput(uid,selectedUID(),0);
    watchdog=[NSTimer timerWithTimeInterval:.25 repeats:YES block:^(NSTimer *timer) {
        if (atomic_load(&capturing)!=uid) return;
        if (now()-started>=600) handleAction(Stop);
        else if (now()-lastFrame > (awaitingRecovery ? 2.0 : 1.5))
            recoverInput(uid,atomic_load(&audioGeneration));
    }];
    [NSRunLoop.mainRunLoop addTimer:watchdog forMode:NSRunLoopCommonModes];
}
