// Copyright 2026 Google LLC

#import "LRBridge.h"

#include <algorithm>
#include <atomic>
#include <memory>
#include <string>
#include <vector>

#include "audio_ring_buffer.h"
#include "demo_roms.h"
#include "emu_util.h"
#include "libretro_host.h"
#include "pixel_convert.h"

NSErrorDomain const LRErrorDomain = @"com.codescv.delta";

static NSString* LRString(const std::string& s) {
  return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding]
             ?: @"";
}

static std::string LRStd(NSString* s) {
  return s ? std::string(s.UTF8String ?: "") : std::string();
}

static void LRSetError(NSError** error, NSInteger code, const std::string& message) {
  if (error) {
    *error = [NSError errorWithDomain:LRErrorDomain
                                 code:code
                             userInfo:@{NSLocalizedDescriptionKey : LRString(message)}];
  }
}

#pragma mark - LRCoreOption

@implementation LRCoreOption

- (instancetype)initWithOption:(const lemuroid::CoreOption&)option {
  if ((self = [super init])) {
    _key = LRString(option.key);
    _title = LRString(option.description);
    _info = LRString(option.info);
    NSMutableArray<NSString*>* values = [NSMutableArray array];
    for (const std::string& v : option.values) [values addObject:LRString(v)];
    NSMutableArray<NSString*>* labels = [NSMutableArray array];
    for (const std::string& l : option.labels) [labels addObject:LRString(l)];
    _values = [values copy];
    _labels = [labels copy];
    _defaultValue = LRString(option.default_value);
    _value = LRString(option.value);
    _visible = option.visible;
  }
  return self;
}

@end

#pragma mark - LRDemoROM

@implementation LRDemoROM

- (instancetype)initWithName:(NSString*)name data:(NSData*)data {
  if ((self = [super init])) {
    _fileName = [name copy];
    _data = [data copy];
  }
  return self;
}

+ (NSArray<LRDemoROM*>*)allDemoROMs {
  NSMutableArray<LRDemoROM*>* roms = [NSMutableArray array];
  for (size_t k = 0; k < lr_demo_rom_count(); ++k) {
    const lr_demo_rom* rom = lr_demo_rom_at(k);
    [roms addObject:[[LRDemoROM alloc] initWithName:@(rom->file_name)
                                               data:[NSData dataWithBytes:rom->data
                                                                   length:rom->size]]];
  }
  return roms;
}

@end

#pragma mark - LREmulatorCore

@implementation LREmulatorCore {
  std::unique_ptr<lemuroid::LibretroHost> _host;
  std::atomic<float> _volume;
}

@synthesize rumbleHandler = _rumbleHandler;
@synthesize logHandler = _logHandler;

+ (NSArray<NSString*>*)builtinCoreIdentifiers {
  NSMutableArray<NSString*>* ids = [NSMutableArray array];
  for (const lemuroid::BuiltinCoreInfo& info : lemuroid::BuiltinCores()) {
    [ids addObject:@(info.id)];
  }
  return ids;
}

- (nullable instancetype)initWithHost:(std::unique_ptr<lemuroid::LibretroHost>)host {
  if (!host) return nil;
  if ((self = [super init])) {
    _host = std::move(host);
    _volume.store(1.0f);
    __weak LREmulatorCore* weakSelf = self;
    _host->SetRumbleCallback([weakSelf](unsigned port, int effect, uint16_t strength) {
      void (^handler)(NSInteger, NSInteger, uint16_t) = weakSelf.rumbleHandler;
      if (handler) handler(port, effect, strength);
    });
    _host->SetLogCallback([weakSelf](int level, const std::string& message) {
      void (^handler)(NSInteger, NSString*) = weakSelf.logHandler;
      if (handler) handler(level, LRString(message));
    });
  }
  return self;
}

- (nullable instancetype)initWithBuiltinCore:(NSString*)identifier error:(NSError**)error {
  std::string message;
  auto host = lemuroid::LibretroHost::CreateBuiltin(LRStd(identifier), &message);
  if (!host) {
    LRSetError(error, 1, message);
    return nil;
  }
  return [self initWithHost:std::move(host)];
}

- (nullable instancetype)initWithDynamicLibraryAtPath:(NSString*)path error:(NSError**)error {
  std::string message;
  auto host = lemuroid::LibretroHost::CreateFromDynamicLibrary(LRStd(path), &message);
  if (!host) {
    LRSetError(error, 2, message);
    return nil;
  }
  return [self initWithHost:std::move(host)];
}

- (NSString*)libraryName {
  return LRString(_host->library_name());
}
- (NSString*)libraryVersion {
  return LRString(_host->library_version());
}
- (NSString*)validExtensions {
  return LRString(_host->valid_extensions());
}
- (BOOL)needsFullPath {
  return _host->need_fullpath();
}

- (void)setSystemDirectory:(NSString*)path {
  _host->SetSystemDirectory(LRStd(path));
}
- (void)setSaveDirectory:(NSString*)path {
  _host->SetSaveDirectory(LRStd(path));
}
- (void)setOptionValue:(NSString*)value forKey:(NSString*)key {
  _host->SetVariable(LRStd(key), LRStd(value));
}
- (nullable NSString*)optionValueForKey:(NSString*)key {
  const std::string value = _host->GetVariable(LRStd(key));
  return value.empty() ? nil : LRString(value);
}
- (NSArray<LRCoreOption*>*)coreOptions {
  NSMutableArray<LRCoreOption*>* out = [NSMutableArray array];
  for (const lemuroid::CoreOption& option : _host->CoreOptions()) {
    [out addObject:[[LRCoreOption alloc] initWithOption:option]];
  }
  return out;
}

- (BOOL)loadGameAtPath:(NSString*)path error:(NSError**)error {
  std::string message;
  if (!_host->LoadGame(LRStd(path), &message)) {
    LRSetError(error, 3, message);
    return NO;
  }
  return YES;
}

- (BOOL)loadGameData:(NSData*)data virtualPath:(NSString*)path error:(NSError**)error {
  std::string message;
  if (!_host->LoadGameFromMemory(LRStd(path), static_cast<const uint8_t*>(data.bytes), data.length,
                                 &message)) {
    LRSetError(error, 3, message);
    return NO;
  }
  return YES;
}

- (void)unloadGame {
  _host->UnloadGame();
}
- (void)reset {
  _host->Reset();
}
- (void)shutdown {
  _host->Shutdown();
}
- (BOOL)gameLoaded {
  return _host->game_loaded();
}
- (BOOL)shutdownRequested {
  return _host->shutdown_requested();
}

- (void)runFrames:(NSInteger)count fastForward:(BOOL)fastForward {
  _host->RunFrames(static_cast<int>(count), fastForward);
}
- (uint64_t)framesRun {
  return _host->frames_run();
}

- (void)setJoypadMask:(uint16_t)mask port:(NSInteger)port {
  if (port < 0) return;
  _host->SetJoypadMask(static_cast<unsigned>(port), mask);
}
- (uint16_t)joypadMaskForPort:(NSInteger)port {
  if (port < 0) return 0;
  return _host->joypad_mask(static_cast<unsigned>(port));
}
- (void)setAnalogStick:(NSInteger)index x:(int16_t)x y:(int16_t)y port:(NSInteger)port {
  if (index < 0 || port < 0) return;
  _host->SetAnalog(static_cast<unsigned>(port), static_cast<unsigned>(index), x, y);
}
- (void)setPointerPressed:(BOOL)pressed x:(int16_t)x y:(int16_t)y {
  _host->SetPointerState(pressed, x, y);
}

- (void)clearCheats {
  _host->ClearCheats();
}
- (void)setCheatAtIndex:(NSInteger)index enabled:(BOOL)enabled code:(NSString*)code {
  if (index < 0) return;
  _host->SetCheat(static_cast<unsigned>(index), enabled, LRStd(code));
}

- (LRPixelFormat)pixelFormat {
  return static_cast<LRPixelFormat>(_host->pixel_format());
}
- (NSInteger)baseWidth {
  return static_cast<NSInteger>(_host->geometry().base_width);
}
- (NSInteger)baseHeight {
  return static_cast<NSInteger>(_host->geometry().base_height);
}
- (float)aspectRatio {
  const lemuroid::VideoGeometry g = _host->geometry();
  if (g.aspect_ratio > 0) return g.aspect_ratio;
  return g.base_height ? static_cast<float>(g.base_width) / g.base_height : 4.0f / 3.0f;
}
- (NSInteger)rotation {
  return static_cast<NSInteger>(_host->rotation());
}
- (double)framesPerSecond {
  return _host->fps();
}
- (double)sampleRate {
  return _host->sample_rate();
}
- (uint64_t)videoSerial {
  return _host->video_serial();
}

- (nullable NSData*)latestFrameRGBAWithWidth:(NSInteger*)width
                                      height:(NSInteger*)height
                                      serial:(uint64_t*)serial {
  std::vector<uint8_t> frame;
  unsigned w = 0, h = 0;
  uint64_t s = 0;
  if (!_host->CopyFrameRgba(&frame, &w, &h, &s)) return nil;
  if (width) *width = static_cast<NSInteger>(w);
  if (height) *height = static_cast<NSInteger>(h);
  if (serial) *serial = s;
  return [NSData dataWithBytes:frame.data() length:frame.size()];
}

- (BOOL)readFrameIntoBuffer:(void*)buffer
                   capacity:(NSInteger)capacity
                      width:(NSInteger*)width
                     height:(NSInteger*)height
                     serial:(uint64_t*)serial {
  unsigned w = 0, h = 0;
  uint64_t s = 0;
  if (capacity <= 0 || !_host->CopyFrameRgbaInto(static_cast<uint8_t*>(buffer),
                                                 static_cast<size_t>(capacity), &w, &h, &s)) {
    return NO;
  }
  if (width) *width = static_cast<NSInteger>(w);
  if (height) *height = static_cast<NSInteger>(h);
  if (serial) *serial = s;
  return YES;
}

- (BOOL)audioMuted {
  return _host->audio_resampler()->muted();
}
- (void)setAudioMuted:(BOOL)audioMuted {
  _host->audio_resampler()->SetMuted(audioMuted);
}
- (float)audioVolume {
  return _volume.load();
}
- (void)setAudioVolume:(float)audioVolume {
  const float clamped = std::clamp(audioVolume, 0.0f, 1.0f);
  _volume.store(clamped);
  _host->audio_resampler()->SetVolume(clamped);
}

- (NSInteger)renderAudioLeft:(float*)left
                       right:(float*)right
                      frames:(NSInteger)frames
                  outputRate:(double)outputRate {
  if (frames <= 0) return 0;
  return static_cast<NSInteger>(
      _host->audio_resampler()->Render(left, right, static_cast<size_t>(frames), outputRate));
}
- (NSInteger)queuedAudioFrames {
  return static_cast<NSInteger>(_host->audio_ring()->AvailableToRead());
}
- (uint64_t)totalAudioFramesWritten {
  return _host->audio_ring()->total_written();
}
- (NSInteger)readAudioInterleaved:(int16_t*)buffer frames:(NSInteger)frames {
  if (frames <= 0) return 0;
  return static_cast<NSInteger>(_host->audio_ring()->Read(buffer, static_cast<size_t>(frames)));
}

- (nullable NSData*)saveStateWithError:(NSError**)error {
  std::vector<uint8_t> state;
  std::string message;
  if (!_host->SerializeState(&state, &message)) {
    LRSetError(error, 4, message);
    return nil;
  }
  return [NSData dataWithBytes:state.data() length:state.size()];
}

- (BOOL)loadState:(NSData*)state error:(NSError**)error {
  std::string message;
  if (!_host->UnserializeState(static_cast<const uint8_t*>(state.bytes), state.length, &message)) {
    LRSetError(error, 5, message);
    return NO;
  }
  return YES;
}

- (NSInteger)saveRAMSize {
  return static_cast<NSInteger>(_host->save_ram_size());
}

- (nullable NSData*)currentSaveRAM {
  const std::vector<uint8_t> sram = _host->SaveRam();
  if (sram.empty()) return nil;
  return [NSData dataWithBytes:sram.data() length:sram.size()];
}

- (BOOL)loadSaveRAM:(NSData*)data error:(NSError**)error {
  std::string message;
  if (!_host->LoadSaveRam(static_cast<const uint8_t*>(data.bytes), data.length, &message)) {
    LRSetError(error, 6, message);
    return NO;
  }
  return YES;
}

@end

#pragma mark - LRFramePacer

@implementation LRFramePacer {
  lemuroid::FramePacer _pacer;
}

- (instancetype)initWithCoreFPS:(double)fps {
  if ((self = [super init])) {
    _pacer.SetCoreFps(fps);
  }
  return self;
}
- (double)coreFPS {
  return _pacer.core_fps();
}
- (void)setCoreFPS:(double)coreFPS {
  _pacer.SetCoreFps(coreFPS);
}
- (NSInteger)speedMultiplier {
  return _pacer.speed_multiplier();
}
- (void)setSpeedMultiplier:(NSInteger)speedMultiplier {
  _pacer.SetSpeedMultiplier(static_cast<int>(speedMultiplier));
}
- (NSInteger)maxFramesPerTick {
  return _pacer.max_frames_per_tick();
}
- (NSInteger)framesForElapsed:(double)seconds {
  return _pacer.FramesForElapsed(seconds);
}
- (void)reset {
  _pacer.Reset();
}

@end

#pragma mark - LRAudioRingBuffer

@implementation LRAudioRingBuffer {
  std::unique_ptr<lemuroid::AudioRingBuffer> _ring;
}

- (instancetype)initWithCapacityFrames:(NSInteger)frames {
  if ((self = [super init])) {
    _ring = std::make_unique<lemuroid::AudioRingBuffer>(
        static_cast<size_t>(std::max<NSInteger>(frames, 2)));
  }
  return self;
}
- (NSInteger)capacityFrames {
  return static_cast<NSInteger>(_ring->capacity_frames());
}
- (NSInteger)availableToRead {
  return static_cast<NSInteger>(_ring->AvailableToRead());
}
- (NSInteger)write:(const int16_t*)interleaved frames:(NSInteger)frames {
  if (frames <= 0) return 0;
  return static_cast<NSInteger>(_ring->Write(interleaved, static_cast<size_t>(frames)));
}
- (NSInteger)read:(int16_t*)interleaved frames:(NSInteger)frames {
  if (frames <= 0) return 0;
  return static_cast<NSInteger>(_ring->Read(interleaved, static_cast<size_t>(frames)));
}

@end

#pragma mark - LRNativeUtil

@implementation LRNativeUtil

+ (uint32_t)crc32OfData:(NSData*)data {
  return lemuroid::Crc32(data.bytes, data.length);
}

+ (uint32_t)crc32Update:(uint32_t)crc bytes:(const void*)bytes length:(NSInteger)length {
  if (length <= 0) return crc;
  return lemuroid::Crc32Update(crc, bytes, static_cast<size_t>(length));
}

+ (nullable NSData*)convertPixels:(NSData*)pixels
                           format:(LRPixelFormat)format
                            width:(NSInteger)width
                           height:(NSInteger)height
                            pitch:(NSInteger)pitch {
  const auto fmt = static_cast<retro_pixel_format>(format);
  const size_t bpp = lemuroid::BytesPerPixel(fmt);
  if (bpp == 0 || width <= 0 || height <= 0 || pitch <= 0 || width > 4096 || height > 4096) {
    return nil;
  }
  const size_t w = static_cast<size_t>(width);
  const size_t h = static_cast<size_t>(height);
  const size_t p = static_cast<size_t>(pitch);
  if (p < w * bpp || pixels.length < p * (h - 1) + w * bpp) return nil;
  NSMutableData* out = [NSMutableData dataWithLength:w * h * 4];
  if (!lemuroid::ConvertToRgba8888(fmt, pixels.bytes, static_cast<unsigned>(w),
                                   static_cast<unsigned>(h), p,
                                   static_cast<uint8_t*>(out.mutableBytes))) {
    return nil;
  }
  return out;
}

@end
