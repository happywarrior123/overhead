#import "AppEQ.h"
#import <CoreAudio/CATapDescription.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CoreAudio.h>
#import <AppKit/AppKit.h>
#import <stdatomic.h>
#import <math.h>
#import <Accelerate/Accelerate.h>

// The process tap and the output share one aggregate device clock.
// The callback reads only the tap stream, which follows the hardware streams.
enum { BandCount = 5 };

typedef struct { double z1[2], z2[2]; } Filter;
typedef struct { float b0,b1,b2,a1,a2; } Coeff;
typedef struct {
    _Atomic(float) gain[BandCount], peak;
    float lastGain[BandCount]; double rate;
    Filter filters[BandCount]; Coeff coeffs[BandCount];
} RenderState;

static AudioObjectPropertyAddress address(NSInteger selector,NSInteger scope) {
    return (AudioObjectPropertyAddress){(UInt32)selector,(UInt32)scope,kAudioObjectPropertyElementMain};
}
static BOOL get(AudioObjectID obj,NSInteger selector,NSInteger scope,void *dst,UInt32 bytes) {
    AudioObjectPropertyAddress a=address(selector,scope);
    return AudioObjectGetPropertyData(obj,&a,0,NULL,&bytes,dst)==noErr;
}
static NSData *ids(AudioObjectID obj,NSInteger selector,NSInteger scope) {
    AudioObjectPropertyAddress a=address(selector,scope); UInt32 size=0;
    if(AudioObjectGetPropertyDataSize(obj,&a,0,NULL,&size)||!size)return [NSData data];
    NSMutableData *data=[NSMutableData dataWithLength:size];
    return get(obj,selector,scope,data.mutableBytes,size)?data:[NSData data];
}
static Coeff band(double hz,double rate,double db) {
    double a=pow(10.,db/40.),w=2*M_PI*fmin(hz,rate*0.4)/rate,alpha=sin(w)/2.0,den=1+alpha/a;
    return (Coeff){(1+alpha*a)/den,-2*cos(w)/den,(1-alpha*a)/den,-2*cos(w)/den,(1-alpha/a)/den};
}
static OSStatus render(AudioObjectID device,const AudioTimeStamp *now,const AudioBufferList *input,
                       const AudioTimeStamp *it,AudioBufferList *output,const AudioTimeStamp *ot,void *ctx) {
    RenderState *s=ctx;
    if(!input->mNumberBuffers||!output->mNumberBuffers)return noErr;
    const AudioBuffer *src=&input->mBuffers[input->mNumberBuffers-1];
    AudioBuffer *dst=&output->mBuffers[0];
    if(!src->mData||!dst->mData||src->mNumberChannels!=2||dst->mNumberChannels!=2)return noErr;
    const float *in=src->mData;float *out=dst->mData;
    UInt32 samples=MIN(src->mDataByteSize,dst->mDataByteSize)/sizeof(float);
    const double hz[BandCount]={50,120,1000,3500,8000};
    for(int b=0;b<BandCount;b++){
        float db=atomic_load_explicit(&s->gain[b],memory_order_relaxed);
        if(db!=s->lastGain[b]){s->coeffs[b]=band(hz[b],s->rate,db);s->lastGain[b]=db;}
    }
    float peak=0;
    for(UInt32 i=0;i<samples;i++){
        int ch=i%2;double x=in[i];
        for(int b=0;b<BandCount;b++){
            Filter *f=&s->filters[b];Coeff c=s->coeffs[b];
            double y=c.b0*x+f->z1[ch];
            f->z1[ch]=c.b1*x-c.a1*y+f->z2[ch];f->z2[ch]=c.b2*x-c.a2*y;x=y;
        }
        out[i]=fmax(-1.,fmin(1.,x)); peak=fmaxf(peak,fabsf(out[i]));
    }
    atomic_store_explicit(&s->peak,peak,memory_order_relaxed); return noErr;
}
@implementation FinchEQ {
    AudioObjectID _tap,_aggregate,_physical,_process;AudioDeviceIOProcID _io;
    RenderState _render;
}
+ (NSDictionary *)sources {
    NSData *data=ids(kAudioObjectSystemObject,kAudioHardwarePropertyProcessObjectList,kAudioObjectPropertyScopeGlobal);
    const AudioObjectID *list=data.bytes;NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(NSUInteger i=0;i<data.length/sizeof(*list);i++){
        pid_t pid=0;UInt32 playing=0;
        get(list[i],kAudioProcessPropertyPID,kAudioObjectPropertyScopeGlobal,&pid,sizeof(pid));
        get(list[i],kAudioProcessPropertyIsRunningOutput,kAudioObjectPropertyScopeGlobal,&playing,sizeof(playing));
        if(!playing||pid<=0||pid==getpid())continue;
        NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        CFStringRef bundle=NULL;get(list[i],kAudioProcessPropertyBundleID,kAudioObjectPropertyScopeGlobal,&bundle,sizeof(bundle));
        NSString *label=CFBridgingRelease(bundle);
        result[@(list[i])]=app.localizedName?:label?:[NSString stringWithFormat:@"Audio process %d",pid];
    }
    return result;
}
+ (NSArray *)audioProcesses {
    NSData *data=ids(kAudioObjectSystemObject,kAudioHardwarePropertyProcessObjectList,kAudioObjectPropertyScopeGlobal);
    const AudioObjectID *list=data.bytes;NSMutableArray *result=[NSMutableArray array];
    for(NSUInteger i=0;i<data.length/sizeof(*list);i++){
        pid_t pid=0;UInt32 playing=0;CFStringRef bundle=NULL;
        get(list[i],kAudioProcessPropertyPID,kAudioObjectPropertyScopeGlobal,&pid,sizeof(pid));
        if(pid<=0||pid==getpid())continue;
        get(list[i],kAudioProcessPropertyIsRunningOutput,kAudioObjectPropertyScopeGlobal,&playing,sizeof(playing));
        get(list[i],kAudioProcessPropertyBundleID,kAudioObjectPropertyScopeGlobal,&bundle,sizeof(bundle));
        NSString *identifier=CFBridgingRelease(bundle)?:@"";
        NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        [result addObject:@{@"object":@(list[i]),@"bundle":identifier,
                            @"name":app.localizedName?:(identifier.length?identifier:[NSString stringWithFormat:@"Audio process %d",pid]),
                            @"playing":@(playing!=0)}];
    }
    return result;
}
- (BOOL)active {return _io!=NULL;}
- (BOOL)routeStillAvailable {
    AudioObjectID current=0;pid_t pid=0;
    return get(kAudioObjectSystemObject,kAudioHardwarePropertyDefaultOutputDevice,kAudioObjectPropertyScopeGlobal,&current,sizeof(current)) && current==_physical && get(_process,kAudioProcessPropertyPID,kAudioObjectPropertyScopeGlobal,&pid,sizeof(pid)) && pid>0;
}
- (float)peak{return atomic_load(&_render.peak);}
- (void)setBand:(NSInteger)i gain:(float)g {if(i>=0&&i<BandCount)atomic_store(&_render.gain[i],fmaxf(-12,fminf(12,g)));}
- (BOOL)startProcess:(NSNumber *)process error:(NSError **)error {
    [self stop];
    CFStringRef uid=NULL;
    get(kAudioObjectSystemObject,kAudioHardwarePropertyDefaultOutputDevice,kAudioObjectPropertyScopeGlobal,&_physical,sizeof(_physical));
    if(!get(_physical,kAudioDevicePropertyDeviceUID,kAudioObjectPropertyScopeGlobal,&uid,sizeof(uid)))return [self fail:@"No output device available." error:error];
    NSString *outputUID=CFBridgingRelease(uid);
    _process=process.unsignedIntValue;
    CATapDescription *desc=[[CATapDescription alloc] initStereoMixdownOfProcesses:@[process]];
    desc.name=@"Overhead app equalizer";desc.privateTap=YES;desc.muteBehavior=CATapMutedWhenTapped;
    OSStatus status=AudioHardwareCreateProcessTap(desc,&_tap);
    if(status)return [self fail:[NSString stringWithFormat:@"Could not open the audio tap (%d). Check System Audio Recording permission.",status] error:error];
    NSDictionary *config=@{@kAudioAggregateDeviceNameKey:@"Overhead EQ",@kAudioAggregateDeviceUIDKey:NSUUID.UUID.UUIDString,
        @kAudioAggregateDeviceIsPrivateKey:@YES,@kAudioAggregateDeviceMainSubDeviceKey:outputUID,
        @kAudioAggregateDeviceSubDeviceListKey:@[@{@kAudioSubDeviceUIDKey:outputUID}],
        @kAudioAggregateDeviceTapListKey:@[@{@kAudioSubTapUIDKey:desc.UUID.UUIDString,@kAudioSubTapDriftCompensationKey:@YES}],
        @kAudioAggregateDeviceTapAutoStartKey:@YES};
    if(AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)config,&_aggregate))return [self fail:@"Could not create the EQ audio route." error:error];
    for(int output=0;output<=1;output++){
        NSData *streams=ids(_aggregate,kAudioDevicePropertyStreams,output?kAudioDevicePropertyScopeOutput:kAudioDevicePropertyScopeInput);
        if(streams.length<sizeof(AudioObjectID))return [self fail:@"Audio route has no usable streams." error:error];
        const AudioObjectID *list=streams.bytes;
        AudioObjectID stream=list[output?0:(streams.length/4-1)];
        AudioStreamBasicDescription fmt={0};
        if(!get(stream,kAudioStreamPropertyVirtualFormat,kAudioObjectPropertyScopeGlobal,&fmt,sizeof(fmt))||
           fmt.mFormatID!=kAudioFormatLinearPCM||!(fmt.mFormatFlags&kAudioFormatFlagIsFloat)||fmt.mBitsPerChannel!=32||
           fmt.mChannelsPerFrame!=2||fmt.mBytesPerFrame!=8||fmt.mSampleRate<=0)
            return [self fail:@"This output needs an interleaved stereo route. Try built-in speakers or stereo headphones." error:error];
        if(output && fabs(_render.rate-fmt.mSampleRate)>1)return [self fail:@"Input and output sample rates differ." error:error];
        _render.rate=fmt.mSampleRate;
    }
    memset(_render.filters,0,sizeof(_render.filters));
    for(int i=0;i<BandCount;i++)_render.lastGain[i]=NAN;
    if(AudioDeviceCreateIOProcID(_aggregate,render,&_render,&_io)||AudioDeviceStart(_aggregate,_io))
        return [self fail:@"macOS could not start the app equalizer." error:error];
    return YES;
}
- (BOOL)fail:(NSString *)reason error:(NSError **)error {
    [self stop];if(error)*error=[NSError errorWithDomain:@"Finch.Audio" code:1 userInfo:@{NSLocalizedDescriptionKey:reason}];return NO;
}
- (void)stop {
    if(_io){AudioDeviceStop(_aggregate,_io);AudioDeviceDestroyIOProcID(_aggregate,_io);_io=NULL;}
    if(_aggregate){AudioHardwareDestroyAggregateDevice(_aggregate);_aggregate=0;}
    if(_tap){AudioHardwareDestroyProcessTap(_tap);_tap=0;}
}
- (void)dealloc{[self stop];}
@end

// The live meter: overall peak, plus a smoothed spectrum for the equalizer's waveform. Audio is
// mixed to mono into a ring; every 512 new samples a 4096-point FFT (fine enough to separate bass notes) (Hann window) is taken and
// summed into log-spaced bands. Everything is allocated before the audio starts.
const NSInteger OverheadSpectrumBands = 64;
const float OverheadSpectrumLowHz = 25, OverheadSpectrumHighHz = 16000;
enum { FFTSize = 4096, FFTLog2 = 12, FFTHop = 512 };

typedef struct {
    _Atomic(float) level;
    double rate;
    float ring[FFTSize];
    int ringPos, sinceFFT;
    float window[FFTSize], frame[FFTSize], real[FFTSize / 2], imag[FFTSize / 2], power[FFTSize / 2];
    FFTSetup fft;
    float spectrum[64];
} MeterState;

static void analyze(MeterState *state) {
    for (int i = 0; i < FFTSize; i++) state->frame[i] = state->ring[(state->ringPos + i) % FFTSize] * state->window[i];
    DSPSplitComplex split = {state->real,state->imag};
    vDSP_ctoz((const DSPComplex *)state->frame,2,&split,1,FFTSize / 2);
    vDSP_fft_zrip(state->fft,&split,1,FFTLog2,kFFTDirection_Forward);
    split.imagp[0] = 0; // Nyquist is packed there; drop it.
    vDSP_zvmags(&split,1,state->power,1,FFTSize / 2);
    double binHz = state->rate / FFTSize;
    double ratio = log((double)OverheadSpectrumHighHz / OverheadSpectrumLowHz);
    for (int band = 0; band < OverheadSpectrumBands; band++) {
        double lo = OverheadSpectrumLowHz * exp(ratio * band / OverheadSpectrumBands);
        double hi = OverheadSpectrumLowHz * exp(ratio * (band + 1) / OverheadSpectrumBands);
        int first = (int)floor(lo / binHz), last = (int)ceil(hi / binHz);
        if (first < 1) first = 1;
        if (last > FFTSize / 2 - 1) last = FFTSize / 2 - 1;
        if (last < first) last = first;
        // Low bands are narrower than one bin; they share the nearest bin's power.
        double sum = 0;
        for (int bin = first; bin <= last; bin++) sum += state->power[bin];
        double mean = sum / (last - first + 1);
        // To decibels relative to a full-scale sine, then 0…1 over a 62 dB range, tilted 3 dB per
        // octave so pink noise (and roughly music) reads level from bass to treble.
        double db = 10 * log10(mean / ((double)FFTSize * FFTSize / 16) + 1e-12);
        db += 3 * log2((lo + hi) / 2 / 1000);
        float value = (float)fmin(1,fmax(0,(db + 66) / 62));
        float previous = state->spectrum[band];
        // Quick to rise, slower to fall, like a level meter.
        state->spectrum[band] = value > previous ? previous + (value - previous) * 0.65f : previous * 0.82f + value * 0.18f;
    }
}

static OSStatus measureAudio(AudioObjectID device,const AudioTimeStamp *now,const AudioBufferList *input,
                            const AudioTimeStamp *it,AudioBufferList *output,const AudioTimeStamp *ot,void *context) {
    MeterState *state = context;
    float peak = 0;
    UInt32 buffers = input->mNumberBuffers;
    if (buffers == 0) return noErr;
    // Interleaved (one buffer of N channels) or one buffer per channel.
    const AudioBuffer *first = &input->mBuffers[0];
    UInt32 channels = buffers == 1 ? (first->mNumberChannels ? first->mNumberChannels : 1) : buffers;
    UInt32 frames = buffers == 1 ? first->mDataByteSize / sizeof(float) / channels : first->mDataByteSize / sizeof(float);
    for (UInt32 f = 0; f < frames; f++) {
        float mix = 0;
        for (UInt32 c = 0; c < channels; c++) {
            const float *samples = buffers == 1 ? first->mData : input->mBuffers[c].mData;
            if (!samples) continue;
            float sample = buffers == 1 ? samples[f * channels + c] : samples[f];
            peak = fmaxf(peak,fabsf(sample));
            mix += sample;
        }
        state->ring[state->ringPos] = mix / channels;
        state->ringPos = (state->ringPos + 1) % FFTSize;
        if (++state->sinceFFT >= FFTHop && state->fft) {
            state->sinceFFT = 0;
            analyze(state);
        }
    }
    atomic_store_explicit(&state->level,fminf(peak,1),memory_order_relaxed);
    return noErr;
}

@implementation OverheadAudioMeter {
    AudioObjectID _tap, _device;
    AudioDeviceIOProcID _io;
    MeterState *_state;
}

- (instancetype)init {
    if ((self = [super init])) {
        _state = calloc(1,sizeof(MeterState));
        _state->rate = 48000;
        _state->fft = vDSP_create_fftsetup(FFTLog2,kFFTRadix2);
        vDSP_hann_window(_state->window,FFTSize,vDSP_HANN_NORM);
    }
    return self;
}

- (float)peak { return atomic_load_explicit(&_state->level,memory_order_relaxed); }

- (void)copySpectrum:(float *)values count:(NSInteger)count {
    // Read while the audio thread writes: a torn value only affects one frame of the drawing.
    for (NSInteger i = 0; i < count; i++) values[i] = i < OverheadSpectrumBands ? _state->spectrum[i] : 0;
}

- (BOOL)startWithError:(NSError **)error {
    if (_io) return YES;
    CATapDescription *description = [[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[]];
    description.name = @"Overhead live waveform";
    description.privateTap = YES;
    description.muteBehavior = CATapUnmuted;
    OSStatus status = AudioHardwareCreateProcessTap(description,&_tap);
    if (!status) {
        AudioStreamBasicDescription format = {0};
        if (!get(_tap,kAudioTapPropertyFormat,kAudioObjectPropertyScopeGlobal,&format,sizeof(format)) ||
            format.mFormatID != kAudioFormatLinearPCM || !(format.mFormatFlags & kAudioFormatFlagIsFloat) ||
            format.mBitsPerChannel != 32) {
            status = kAudioDeviceUnsupportedFormatError;
        }
        if (!status && format.mSampleRate > 0) _state->rate = format.mSampleRate;
    }
    if (!status) {
        NSDictionary *config = @{
            @kAudioAggregateDeviceNameKey:@"Overhead waveform",
            @kAudioAggregateDeviceUIDKey:NSUUID.UUID.UUIDString,
            @kAudioAggregateDeviceIsPrivateKey:@YES,
            @kAudioAggregateDeviceTapListKey:@[@{@kAudioSubTapUIDKey:description.UUID.UUIDString}],
            @kAudioAggregateDeviceTapAutoStartKey:@YES
        };
        status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)config,&_device);
    }
    if (!status) status = AudioDeviceCreateIOProcID(_device,measureAudio,_state,&_io);
    if (!status) status = AudioDeviceStart(_device,_io);
    if (!status) return YES;
    [self stop];
    if (error) *error = [NSError errorWithDomain:@"Overhead.AudioMeter" code:status userInfo:@{
        NSLocalizedDescriptionKey:@"Live Waveform couldn’t start. Check Overhead’s System Audio Recording access in System Settings."
    }];
    return NO;
}

- (void)stop {
    if (_io) {
        AudioDeviceStop(_device,_io);
        AudioDeviceDestroyIOProcID(_device,_io);
        _io = NULL;
    }
    if (_device) { AudioHardwareDestroyAggregateDevice(_device); _device = 0; }
    if (_tap) { AudioHardwareDestroyProcessTap(_tap); _tap = 0; }
    atomic_store_explicit(&_state->level,0,memory_order_relaxed);
    memset(_state->spectrum,0,sizeof(_state->spectrum));
}

- (void)dealloc {
    [self stop];
    if (_state->fft) vDSP_destroy_fftsetup(_state->fft);
    free(_state);
}
@end
