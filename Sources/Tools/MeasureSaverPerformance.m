#import <AppKit/AppKit.h>
#import <ScreenSaver/ScreenSaver.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>

static const NSUInteger MaximumPresentedSamples = 8192;

static MTKView *findCanvas(NSView *view) {
    if ([view isKindOfClass:MTKView.class]) return (MTKView *)view;
    for (NSView *child in view.subviews) {
        MTKView *canvas = findCanvas(child);
        if (canvas) return canvas;
    }
    return nil;
}

static void pumpUntil(CFTimeInterval deadline) {
    while (CACurrentMediaTime() < deadline) {
        @autoreleasepool {
            NSTimeInterval remaining = deadline - CACurrentMediaTime();
            [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:MIN(0.02, MAX(0, remaining))]];
        }
    }
}

@interface PresentationProbe : NSObject <MTKViewDelegate>
@property(nonatomic, strong) id<MTKViewDelegate> original;
@property(nonatomic) CFTimeInterval measurementStart;
@property(nonatomic) CFTimeInterval measurementEnd;
- (NSDictionary *)measurements;
@end

@implementation PresentationProbe {
    NSLock *_lock;
    NSMutableArray<NSNumber *> *_presentedTimes;
    NSMutableSet<NSNumber *> *_observedDrawableIDs;
    NSUInteger _drawCalls;
    NSUInteger _nilDrawableDrawCalls;
    NSUInteger _registeredHandlers;
    NSUInteger _completedHandlers;
    NSUInteger _skippedPresentations;
    NSUInteger _sampleOverflow;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = [[NSLock alloc] init];
        _presentedTimes = [NSMutableArray array];
        _observedDrawableIDs = [NSMutableSet set];
    }
    return self;
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    [self.original mtkView:view drawableSizeWillChange:size];
}

- (void)drawInMTKView:(MTKView *)view {
    CFTimeInterval drawTime = CACurrentMediaTime();
    BOOL measuring = drawTime >= self.measurementStart && drawTime < self.measurementEnd;
    [_lock lock];
    if (measuring) _drawCalls++;
    [_lock unlock];

    // Asking MTKView for its current drawable returns the same drawable that the
    // original renderer uses below. No extra render pass, texture or GPU work is
    // inserted. This proxy observes actual display presentation, not GPU timing.
    id<CAMetalDrawable> drawable = view.currentDrawable;
    if (drawable) {
        [_lock lock];
        _registeredHandlers++;
        [_lock unlock];
        __weak PresentationProbe *weakSelf = self;
        [drawable addPresentedHandler:^(id<MTLDrawable> presented) {
            PresentationProbe *probe = weakSelf;
            if (!probe) return;
            CFTimeInterval timestamp = presented.presentedTime;
            NSNumber *identifier = @(presented.drawableID);
            [probe->_lock lock];
            probe->_completedHandlers++;
            // Metal documents zero as a skipped or unpresented frame. Keep that
            // distinct from the renderer's private semaphore, which is not observable.
            if (!isfinite(timestamp) || timestamp <= 0) {
                probe->_skippedPresentations++;
            } else if (timestamp >= probe.measurementStart && timestamp < probe.measurementEnd &&
                       ![probe->_observedDrawableIDs containsObject:identifier]) {
                if (probe->_presentedTimes.count < MaximumPresentedSamples) {
                    [probe->_observedDrawableIDs addObject:identifier];
                    [probe->_presentedTimes addObject:@(timestamp)];
                } else {
                    probe->_sampleOverflow++;
                }
            }
            [probe->_lock unlock];
        }];
    } else if (measuring) {
        [_lock lock];
        _nilDrawableDrawCalls++;
        [_lock unlock];
    }
    [self.original drawInMTKView:view];
}

- (NSDictionary *)measurements {
    [_lock lock];
    NSArray<NSNumber *> *timestamps = [_presentedTimes sortedArrayUsingSelector:@selector(compare:)];
    NSUInteger drawCalls = _drawCalls;
    NSUInteger nilDrawables = _nilDrawableDrawCalls;
    NSUInteger registered = _registeredHandlers;
    NSUInteger completed = _completedHandlers;
    NSUInteger skipped = _skippedPresentations;
    NSUInteger overflow = _sampleOverflow;
    [_lock unlock];

    NSMutableArray<NSNumber *> *intervals = [NSMutableArray array];
    for (NSUInteger index = 1; index < timestamps.count; index++) {
        double interval = timestamps[index].doubleValue - timestamps[index - 1].doubleValue;
        if (isfinite(interval) && interval > 0) [intervals addObject:@(interval * 1000)];
    }
    [intervals sortUsingSelector:@selector(compare:)];
    id median = NSNull.null;
    id percentile95 = NSNull.null;
    id intervalFPS = NSNull.null;
    if (intervals.count > 0) {
        NSUInteger middle = intervals.count / 2;
        median = intervals.count % 2 ? intervals[middle] : @((intervals[middle - 1].doubleValue + intervals[middle].doubleValue) / 2);
        NSUInteger percentileIndex = (NSUInteger)ceil(0.95 * intervals.count) - 1;
        percentile95 = intervals[MIN(percentileIndex, intervals.count - 1)];
        double span = timestamps.lastObject.doubleValue - timestamps.firstObject.doubleValue;
        if (span > 0) intervalFPS = @((timestamps.count - 1) / span);
    }
    double duration = self.measurementEnd - self.measurementStart;
    return @{
        @"measurementSeconds": @(duration),
        @"presentedFrames": @(timestamps.count),
        @"actualPresentedFPS": @(timestamps.count / duration),
        @"presentationIntervalFPS": intervalFPS,
        @"medianPresentationIntervalMs": median,
        @"p95PresentationIntervalMs": percentile95,
        @"drawCalls": @(drawCalls),
        @"drawCallsWithoutDrawable": @(nilDrawables),
        @"rendererDroppedWaits": NSNull.null,
        @"presentHandlersRegisteredIncludingWarmup": @(registered),
        @"presentHandlersCompletedIncludingWarmup": @(completed),
        @"presentHandlersNotObservedByEnd": @(registered >= completed ? registered - completed : 0),
        @"zeroOrInvalidPresentedTimesIncludingWarmup": @(skipped),
        @"sampleOverflow": @(overflow),
        @"sampleLimit": @(MaximumPresentedSamples),
        @"timingMethod": @"MTLDrawable presentedTime filtered to the measurement window; unique drawableID; not GPU execution time",
        @"droppedWaitsNote": @"The loaded renderer's private in-flight semaphore is not observable; draw calls without an observed presentation are not classified as semaphore drops."
    };
}
@end

static BOOL writeReport(NSDictionary *report, NSString *path, NSError **error) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:error];
    if (!data) return NO;
    NSString *directory = path.stringByDeletingLastPathComponent;
    if (directory.length > 0 && ![[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    return [data writeToFile:path options:NSDataWritingAtomic error:error];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3 && argc != 4) {
            fprintf(stderr, "Usage: MeasureSaverPerformance /path/Starry\\ Night.saver /path/report.json [seconds: 6...120]\n");
            return 2;
        }
        double measurementSeconds = argc == 4 ? strtod(argv[3], NULL) : 6.0;
        if (!isfinite(measurementSeconds) || measurementSeconds < 6 || measurementSeconds > 120) {
            fprintf(stderr, "Measurement duration must be between 6 and 120 seconds.\n");
            return 2;
        }
        NSString *bundlePath = [[NSString stringWithUTF8String:argv[1]] stringByStandardizingPath];
        NSString *outputPath = [[NSString stringWithUTF8String:argv[2]] stringByStandardizingPath];
        [NSApplication sharedApplication];
        // A presentation probe must be allowed to display a real window.
        // Prohibited is for background-only processes and cannot establish FPS.
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        NSWindow *window = nil;
        ScreenSaverView *saver = nil;
        MTKView *canvas = nil;
        PresentationProbe *probe = nil;
        int result = 1;
        @try {
            NSError *error = nil;
            NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
            if (!bundle || ![bundle loadAndReturnError:&error]) {
                fprintf(stderr, "Could not load saver: %s\n", (error.localizedDescription ?: @"bundle missing").UTF8String);
                return 1;
            }
            Class principal = bundle.principalClass;
            if (![principal isSubclassOfClass:ScreenSaverView.class]) {
                fprintf(stderr, "Bundle principal class is not a ScreenSaverView\n");
                return 1;
            }
            NSScreen *screen = NSScreen.mainScreen;
            if (!screen) {
                fprintf(stderr, "No main screen is available for presentation measurement\n");
                return 1;
            }
            saver = [[principal alloc] initWithFrame:NSMakeRect(0, 0, screen.frame.size.width, screen.frame.size.height) isPreview:YES];
            if (!saver) {
                fprintf(stderr, "Could not initialize saver\n");
                return 1;
            }
            window = [[NSWindow alloc] initWithContentRect:screen.frame styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered defer:NO screen:screen];
            window.releasedWhenClosed = NO;
            window.level = NSScreenSaverWindowLevel;
            window.ignoresMouseEvents = YES;
            window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
            window.contentView = saver;
            [window setFrame:screen.frame display:YES];
            [saver layoutSubtreeIfNeeded];
            canvas = findCanvas(saver);
            if (!canvas || !canvas.delegate || !canvas.device) {
                fprintf(stderr, "Saver did not create a Metal view with a delegate\n");
                return 1;
            }
            probe = [[PresentationProbe alloc] init];
            probe.original = canvas.delegate;
            // Configure these before a frame can reach a presentation callback.
            CFTimeInterval beganAt = CACurrentMediaTime();
            probe.measurementStart = beganAt + 2.0;
            probe.measurementEnd = probe.measurementStart + measurementSeconds;
            canvas.delegate = probe;
            [window orderFrontRegardless];
            [NSApp activateIgnoringOtherApps:YES];
            [saver startAnimation];
            pumpUntil(probe.measurementEnd);
            [saver stopAnimation];
            // Allow already-committed drawables to deliver callbacks, retaining
            // their original presentedTime for the measurement-window filter.
            pumpUntil(CACurrentMediaTime() + 0.35);

            NSMutableDictionary *report = [[probe measurements] mutableCopy];
            report[@"bundlePath"] = bundle.bundlePath;
            report[@"bundleVersion"] = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: NSNull.null;
            report[@"bundleBuild"] = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: NSNull.null;
            report[@"requestedFPS"] = @(canvas.preferredFramesPerSecond);
            report[@"hostIsPreviewFlag"] = @YES;
            report[@"warmupSeconds"] = @2;
            report[@"drawableSize"] = @{@"width": @(canvas.drawableSize.width), @"height": @(canvas.drawableSize.height)};
            report[@"viewSizePoints"] = @{@"width": @(canvas.bounds.size.width), @"height": @(canvas.bounds.size.height)};
            report[@"backingScale"] = @(window.backingScaleFactor);
            report[@"displayMaximumFPS"] = @(screen.maximumFramesPerSecond);
            report[@"windowVisible"] = @(window.visible);
            report[@"windowOcclusionVisible"] = @((window.occlusionState & NSWindowOcclusionStateVisible) != 0);
            report[@"windowOnActiveSpace"] = @(window.onActiveSpace);
            CGDirectDisplayID displayID = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
            report[@"displayActive"] = @(CGDisplayIsActive(displayID));
            report[@"displayAsleep"] = @(CGDisplayIsAsleep(displayID));
            report[@"device"] = canvas.device.name ?: NSNull.null;
            report[@"metalTimerPausedAfterStop"] = @(canvas.isPaused);
            report[@"timestamp"] = [[[NSISO8601DateFormatter alloc] init] stringFromDate:NSDate.date];
            if (!writeReport(report, outputPath, &error)) {
                fprintf(stderr, "Could not write report: %s\n", error.localizedDescription.UTF8String);
                return 1;
            }
            printf("Requested %ldfps; presented %.2ffps; native %.0f×%.0f; report: %s\n",
                   (long)canvas.preferredFramesPerSecond, [report[@"actualPresentedFPS"] doubleValue],
                   canvas.drawableSize.width, canvas.drawableSize.height, outputPath.UTF8String);
            result = [report[@"presentedFrames"] unsignedIntegerValue] >= 2 && [report[@"sampleOverflow"] unsignedIntegerValue] == 0 ? 0 : 1;
            if (result != 0) fprintf(stderr, "Insufficient valid presentations or sample overflow; inspect the report before interpreting FPS.\n");
        } @catch (NSException *exception) {
            fprintf(stderr, "Presentation measurement failed: %s\n", exception.description.UTF8String);
            result = 1;
        } @finally {
            [saver stopAnimation];
            canvas.delegate = probe.original;
            [window orderOut:nil];
            [window close];
        }
        return result;
    }
}
