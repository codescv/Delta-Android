// Copyright 2026 Google LLC

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const LRErrorDomain;

typedef NS_ENUM(NSInteger, LRPixelFormat) {
  LRPixelFormat0RGB1555 NS_SWIFT_NAME(rgb1555) = 0,
      LRPixelFormatXRGB8888 NS_SWIFT_NAME(xrgb8888) = 1,
                                          LRPixelFormatRGB565 NS_SWIFT_NAME(rgb565) = 2,
      };

typedef NS_ENUM(NSInteger, LRJoypadButton) {
  LRJoypadButtonB = 0,
  LRJoypadButtonY = 1,
  LRJoypadButtonSelect = 2,
  LRJoypadButtonStart = 3,
  LRJoypadButtonUp = 4,
  LRJoypadButtonDown = 5,
  LRJoypadButtonLeft = 6,
  LRJoypadButtonRight = 7,
  LRJoypadButtonA = 8,
  LRJoypadButtonX = 9,
  LRJoypadButtonL = 10,
  LRJoypadButtonR = 11,
  LRJoypadButtonL2 = 12,
  LRJoypadButtonR2 = 13,
  LRJoypadButtonL3 = 14,
  LRJoypadButtonR3 = 15,
};

NS_SWIFT_SENDABLE
@interface LRCoreOption : NSObject
@property(nonatomic, readonly, copy) NSString* key;
@property(nonatomic, readonly, copy) NSString* title;
@property(nonatomic, readonly, copy) NSString* info;
@property(nonatomic, readonly, copy) NSArray<NSString*>* values;
@property(nonatomic, readonly, copy) NSArray<NSString*>* labels;
@property(nonatomic, readonly, copy) NSString* defaultValue;
@property(nonatomic, readonly, copy) NSString* value;
@property(nonatomic, readonly) BOOL visible;
@end

NS_SWIFT_SENDABLE
@interface LRDemoROM : NSObject
@property(nonatomic, readonly, copy) NSString* fileName;
@property(nonatomic, readonly, copy) NSData* data;
+ (NSArray<LRDemoROM*>*)allDemoROMs;
@end

NS_SWIFT_SENDABLE
@interface LREmulatorCore : NSObject

@property(class, nonatomic, readonly) NSArray<NSString*>* builtinCoreIdentifiers;

- (nullable instancetype)initWithBuiltinCore:(NSString*)identifier error:(NSError**)error;
- (nullable instancetype)initWithDynamicLibraryAtPath:(NSString*)path error:(NSError**)error;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, readonly, copy) NSString* libraryName;
@property(nonatomic, readonly, copy) NSString* libraryVersion;
@property(nonatomic, readonly, copy) NSString* validExtensions;
@property(nonatomic, readonly) BOOL needsFullPath;

- (void)setSystemDirectory:(NSString*)path NS_SWIFT_NAME(setSystemDirectory(_:));
- (void)setSaveDirectory:(NSString*)path NS_SWIFT_NAME(setSaveDirectory(_:));
- (void)setOptionValue:(NSString*)value forKey:(NSString*)key NS_SWIFT_NAME(setOption(_:forKey:));
- (nullable NSString*)optionValueForKey:(NSString*)key NS_SWIFT_NAME(optionValue(forKey:));
@property(nonatomic, readonly, copy) NSArray<LRCoreOption*>* coreOptions;

@property(atomic, copy, nullable) void (^rumbleHandler)
    (NSInteger port, NSInteger effect, uint16_t strength);
@property(atomic, copy, nullable) void (^logHandler)(NSInteger level, NSString* message);

- (BOOL)loadGameAtPath:(NSString*)path error:(NSError**)error NS_SWIFT_NAME(loadGame(atPath:));
- (BOOL)loadGameData:(NSData*)data
         virtualPath:(NSString*)path
               error:(NSError**)error NS_SWIFT_NAME(loadGame(data:virtualPath:));
- (void)unloadGame;
- (void)reset;
- (void)shutdown;
@property(nonatomic, readonly) BOOL gameLoaded;
@property(nonatomic, readonly) BOOL shutdownRequested;

- (void)runFrames:(NSInteger)count
      fastForward:(BOOL)fastForward NS_SWIFT_NAME(runFrames(_:fastForward:));
@property(nonatomic, readonly) uint64_t framesRun;

// Input.
- (void)setJoypadMask:(uint16_t)mask port:(NSInteger)port NS_SWIFT_NAME(setJoypadMask(_:port:));
- (uint16_t)joypadMaskForPort:(NSInteger)port NS_SWIFT_NAME(joypadMask(port:));
- (void)setAnalogStick:(NSInteger)index
                     x:(int16_t)x
                     y:(int16_t)y
                  port:(NSInteger)port NS_SWIFT_NAME(setAnalogStick(_:x:y:port:));
- (void)setPointerPressed:(BOOL)pressed
                        x:(int16_t)x
                        y:(int16_t)y NS_SWIFT_NAME(setPointerPressed(_:x:y:));

// Cheats.
- (void)clearCheats;
- (void)setCheatAtIndex:(NSInteger)index
                enabled:(BOOL)enabled
                   code:(NSString*)code NS_SWIFT_NAME(setCheat(index:enabled:code:));

// Video.
@property(nonatomic, readonly) LRPixelFormat pixelFormat;
@property(nonatomic, readonly) NSInteger baseWidth;
@property(nonatomic, readonly) NSInteger baseHeight;
@property(nonatomic, readonly) float aspectRatio;
@property(nonatomic, readonly) NSInteger rotation;
@property(nonatomic, readonly) double framesPerSecond;
@property(nonatomic, readonly) double sampleRate;
@property(nonatomic, readonly) uint64_t videoSerial;
- (nullable NSData*)latestFrameRGBAWithWidth:(nullable NSInteger*)width
                                      height:(nullable NSInteger*)height
                                      serial:(nullable uint64_t*)serial
    NS_SWIFT_NAME(latestFrameRGBA(width:height:serial:));
- (BOOL)readFrameIntoBuffer:(void*)buffer
                   capacity:(NSInteger)capacity
                      width:(nullable NSInteger*)width
                     height:(nullable NSInteger*)height
                     serial:(nullable uint64_t*)serial
    NS_SWIFT_NAME(readFrame(into:capacity:width:height:serial:));

// Audio.
@property(nonatomic) BOOL audioMuted;
@property(nonatomic) float audioVolume;
- (NSInteger)renderAudioLeft:(float*)left
                       right:(float*)right
                      frames:(NSInteger)frames
                  outputRate:(double)outputRate
    NS_SWIFT_NAME(renderAudio(left:right:frames:outputRate:));
@property(nonatomic, readonly) NSInteger queuedAudioFrames;
@property(nonatomic, readonly) uint64_t totalAudioFramesWritten;
- (NSInteger)readAudioInterleaved:(int16_t*)buffer
                           frames:(NSInteger)frames NS_SWIFT_NAME(readAudioInterleaved(_:frames:));

// Save states and battery SRAM.
- (nullable NSData*)saveStateWithError:(NSError**)error NS_SWIFT_NAME(saveState());
- (BOOL)loadState:(NSData*)state error:(NSError**)error NS_SWIFT_NAME(loadState(_:));
@property(nonatomic, readonly) NSInteger saveRAMSize;
- (nullable NSData*)currentSaveRAM NS_SWIFT_NAME(currentSaveRAM());
- (BOOL)loadSaveRAM:(NSData*)data error:(NSError**)error NS_SWIFT_NAME(loadSaveRAM(_:));

@end

@interface LRFramePacer : NSObject
- (instancetype)initWithCoreFPS:(double)fps;
@property(nonatomic) double coreFPS;
@property(nonatomic) NSInteger speedMultiplier;
@property(nonatomic, readonly) NSInteger maxFramesPerTick;
- (NSInteger)framesForElapsed:(double)seconds NS_SWIFT_NAME(frames(forElapsed:));
- (void)reset;
@end

NS_SWIFT_SENDABLE
@interface LRAudioRingBuffer : NSObject
- (instancetype)initWithCapacityFrames:(NSInteger)frames;
@property(nonatomic, readonly) NSInteger capacityFrames;
@property(nonatomic, readonly) NSInteger availableToRead;
- (NSInteger)write:(const int16_t*)interleaved
            frames:(NSInteger)frames NS_SWIFT_NAME(write(_:frames:));
- (NSInteger)read:(int16_t*)interleaved frames:(NSInteger)frames NS_SWIFT_NAME(read(_:frames:));
@end

@interface LRNativeUtil : NSObject
+ (uint32_t)crc32OfData:(NSData*)data;
+ (uint32_t)crc32Update:(uint32_t)crc
                  bytes:(const void*)bytes
                 length:(NSInteger)length NS_SWIFT_NAME(crc32Update(_:bytes:length:));
+ (nullable NSData*)convertPixels:(NSData*)pixels
                           format:(LRPixelFormat)format
                            width:(NSInteger)width
                           height:(NSInteger)height
                            pitch:(NSInteger)pitch
    NS_SWIFT_NAME(convertPixels(_:format:width:height:pitch:));
@end

NS_ASSUME_NONNULL_END
