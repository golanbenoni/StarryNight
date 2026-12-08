#import <AppKit/AppKit.h>
#import <ScreenSaver/ScreenSaver.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <float.h>

static const NSUInteger MaximumPresentedSamples = 8192;

static MTKView *findCanvas(NSView *view) {
    if ([view isKindOfClass:MTKView.class]) return (MTKView *)view;
    for (NSView *child in view.subviews) {
        MTKView *canvas = findCanvas(child);
        if (canvas) return canvas;
    }
    return nil;
}

static NSView *findDiagnosticsView(NSView *view) {
    if ([view respondsToSelector:NSSelectorFromString(@"displayDiagnostics")]) return view;
    for (NSView *child in view.subviews) {
        NSView *found = findDiagnosticsView(child);
        if (found) return found;
    }
    return nil;
}

static NSDictionary *rendererDiagnostics(NSView *view) {
    id value = view ? [view valueForKey:@"displayDiagnostics"] : nil;
    return [value isKindOfClass:NSDictionary.class] ? [value copy] : @{};
}

static void pumpUntil(CFTimeInterval deadline) {
    while (CACurrentMediaTime() < deadline) {
        @autoreleasepool {
            NSTimeInterval remaining = deadline - CACurrentMediaTime();
            // Match NSApplication's normal event loop: run-loop timers alone
            // do not dispatch window-server events or update AppKit windows.
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                                              untilDate:[NSDate dateWithTimeIntervalSinceNow:MIN(0.02, MAX(0, remaining))]
                                                 inMode:NSDefaultRunLoopMode
                                                dequeue:YES];
            if (event) [NSApp sendEvent:event];
            [NSApp updateWindows];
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

@interface DisplayProbeContext : NSObject
@property(nonatomic, strong) NSScreen *screen;
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) ScreenSaverView *saver;
@property(nonatomic, strong) MTKView *canvas;
@property(nonatomic, strong) PresentationProbe *probe;
@property(nonatomic, strong) NSView *diagnosticsView;
@property(nonatomic, copy) NSDictionary *startVisibility;
@property(nonatomic, copy) NSDictionary *startDiagnostics;
@property(nonatomic, copy) NSDictionary *endDiagnostics;
@end
@implementation DisplayProbeContext
@end

static NSDictionary *sizeRecord(CGSize size) {
    return @{@"width": @(size.width), @"height": @(size.height)};
}

static NSDictionary *displayVisibility(DisplayProbeContext *context) {
    CGDirectDisplayID identifier = [context.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    return @{
        @"windowVisible": @(context.window.visible),
        @"windowOcclusionVisible": @((context.window.occlusionState & NSWindowOcclusionStateVisible) != 0),
        @"windowOnActiveSpace": @(context.window.onActiveSpace),
        @"displayActive": @(CGDisplayIsActive(identifier)),
        @"displayAsleep": @(CGDisplayIsAsleep(identifier))
    };
}

static BOOL writeReport(NSDictionary *report, NSString *path, NSError **error) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:error];
    if (!data) return NO;
    NSString *directory = path.stringByDeletingLastPathComponent;
    if (directory.length > 0 && ![[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    return [data writeToFile:path options:NSDataWritingAtomic error:error];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        BOOL allDisplays = NO;
        NSMutableArray<NSString *> *arguments = [NSMutableArray array];
        for (int index = 1; index < argc; ++index) {
            NSString *argument = [NSString stringWithUTF8String:argv[index]];
            if ([argument isEqualToString:@"--all-displays"]) allDisplays = YES;
            else [arguments addObject:argument];
        }
        if (arguments.count != 2 && arguments.count != 3) {
            fprintf(stderr, "Usage: MeasureSaverPerformance [--all-displays] /path/Starry\\ Night.saver /path/report.json [seconds: 6...120]\n");
            return 2;
        }
        char *durationEnd = NULL;
        double measurementSeconds = arguments.count == 3 ? strtod(arguments[2].UTF8String, &durationEnd) : 6.0;
        if (!isfinite(measurementSeconds) || measurementSeconds < 6 || measurementSeconds > 120 ||
            (durationEnd && *durationEnd != '\0')) {
            fprintf(stderr, "Measurement duration must be between 6 and 120 seconds.\n");
            return 2;
        }
        NSString *bundlePath = [arguments[0] stringByStandardizingPath];
        NSString *outputPath = [arguments[1] stringByStandardizingPath];
        [NSApplication sharedApplication];
        // A presentation probe must be allowed to display a real window.
        // Prohibited is for background-only processes and cannot establish FPS.
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        NSMutableArray<DisplayProbeContext *> *contexts = [NSMutableArray array];
        NSTimer *hostHeartbeat = nil;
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
            NSScreen *mainScreen = NSScreen.mainScreen;
            NSArray<NSScreen *> *screens = allDisplays ? NSScreen.screens : (mainScreen ? @[mainScreen] : @[]);
            if (screens.count == 0) {
                fprintf(stderr, "No screens are available for presentation measurement\n");
                return 1;
            }
            // Every selected display gets the real bundle and its own renderer.
            // Setup and drawable sizing finish before a common warmup begins.
            for (NSScreen *screen in screens) {
                DisplayProbeContext *context = [[DisplayProbeContext alloc] init];
                context.screen = screen;
                [contexts addObject:context];
                ScreenSaverView *saver = [[principal alloc] initWithFrame:NSMakeRect(0, 0, screen.frame.size.width, screen.frame.size.height) isPreview:YES];
                context.saver = saver;
                if (!saver) {
                    fprintf(stderr, "Could not initialize saver for display %s\n", screen.localizedName.UTF8String);
                    return 1;
                }
                [saver stopAnimation];
                NSWindow *window = [[NSWindow alloc] initWithContentRect:screen.frame styleMask:NSWindowStyleMaskBorderless
                                                               backing:NSBackingStoreBuffered defer:NO screen:screen];
                context.window = window;
                window.releasedWhenClosed = NO;
                window.level = NSScreenSaverWindowLevel;
                window.ignoresMouseEvents = YES;
                window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
                window.contentView = saver;
                [window setFrame:screen.frame display:YES];
                [saver layoutSubtreeIfNeeded];
                context.canvas = findCanvas(saver);
                context.diagnosticsView = findDiagnosticsView(saver);
                if (!context.canvas || !context.canvas.delegate || !context.canvas.device) {
                    fprintf(stderr, "Saver did not create a Metal view for display %s\n", screen.localizedName.UTF8String);
                    return 1;
                }
                context.probe = [[PresentationProbe alloc] init];
                context.probe.original = context.canvas.delegate;
                context.probe.measurementStart = DBL_MAX;
                context.probe.measurementEnd = DBL_MAX;
                context.canvas.delegate = context.probe;
            }
            CFTimeInterval beganAt = CACurrentMediaTime(), measurementStart = beganAt + 2.0;
            CFTimeInterval measurementEnd = measurementStart + measurementSeconds;
            for (DisplayProbeContext *context in contexts) {
                context.probe.measurementStart = measurementStart;
                context.probe.measurementEnd = measurementEnd;
                [context.window orderFrontRegardless];
            }
            [NSApp activateIgnoringOtherApps:YES];
            for (DisplayProbeContext *context in contexts) [context.saver startAnimation];
            // Mimic the host's low-frequency animateOneFrame callback, including
            // session lease renewal, while Metal retains its own display timer.
            hostHeartbeat = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *timer) {
                for (DisplayProbeContext *context in contexts) [context.saver animateOneFrame];
            }];
            pumpUntil(measurementStart);
            for (DisplayProbeContext *context in contexts) {
                context.startVisibility = displayVisibility(context);
                context.startDiagnostics = rendererDiagnostics(context.diagnosticsView);
            }
            pumpUntil(measurementEnd);
            // Capture all clocks before stopAnimation releases any session lease.
            for (DisplayProbeContext *context in contexts)
                context.endDiagnostics = rendererDiagnostics(context.diagnosticsView);
            [hostHeartbeat invalidate];
            for (DisplayProbeContext *context in contexts) [context.saver stopAnimation];
            // Allow already-committed drawables to deliver callbacks, retaining
            // their original presentedTime for the measurement-window filter.
            pumpUntil(CACurrentMediaTime() + 0.35);

            NSMutableArray<NSDictionary *> *displayReports = [NSMutableArray array];
            BOOL everyDisplayValid = YES;
            BOOL clocksAvailable = YES;
            double epochMinimum = DBL_MAX, epochMaximum = -DBL_MAX;
            double animationMinimum = DBL_MAX, animationMaximum = -DBL_MAX;
            double careMinimum = DBL_MAX, careMaximum = -DBL_MAX;
            for (DisplayProbeContext *context in contexts) {
                NSWindow *window = context.window;
                NSScreen *screen = context.screen;
                MTKView *canvas = context.canvas;
                NSMutableDictionary *item = [[context.probe measurements] mutableCopy];
                NSRect backing = [canvas convertRectToBacking:canvas.bounds];
                CGSize expected = CGSizeMake(MAX(1, round(backing.size.width)), MAX(1, round(backing.size.height)));
                BOOL backingMatches = fabs(canvas.drawableSize.width - expected.width) < .01 && fabs(canvas.drawableSize.height - expected.height) < .01;
                BOOL valid = [item[@"presentedFrames"] unsignedIntegerValue] >= 2 &&
                    [item[@"sampleOverflow"] unsignedIntegerValue] == 0 && backingMatches;
                everyDisplayValid = everyDisplayValid && valid;
                item[@"validPresentationMeasurement"] = @(valid);
                item[@"displayID"] = screen.deviceDescription[@"NSScreenNumber"] ?: NSNull.null;
                item[@"displayName"] = screen.localizedName ?: @"";
                item[@"requestedFPS"] = @(canvas.preferredFramesPerSecond);
                item[@"hostIsPreviewFlag"] = @YES;
                item[@"drawableSize"] = sizeRecord(canvas.drawableSize);
                item[@"expectedDrawableSizeFromBackingConversion"] = sizeRecord(expected);
                item[@"drawableMatchesBackingConversion"] = @(backingMatches);
                item[@"viewSizePoints"] = sizeRecord(canvas.bounds.size);
                item[@"screenFramePoints"] = @{@"x": @(screen.frame.origin.x), @"y": @(screen.frame.origin.y),
                    @"width": @(screen.frame.size.width), @"height": @(screen.frame.size.height)};
                item[@"backingScale"] = @(window.backingScaleFactor);
                item[@"displayMaximumFPS"] = @(screen.maximumFramesPerSecond);
                [item addEntriesFromDictionary:displayVisibility(context)];
                item[@"visibilityAtMeasurementStart"] = context.startVisibility ?: @{};
                item[@"rendererDiagnosticsAtMeasurementStart"] = context.startDiagnostics ?: @{};
                item[@"rendererDiagnosticsAtMeasurementEnd"] = context.endDiagnostics ?: @{};
                NSDictionary *clocks = context.endDiagnostics;
                BOOL hasClocks = [clocks[@"sessionEpoch"] isKindOfClass:NSNumber.class] &&
                    [clocks[@"animationTime"] isKindOfClass:NSNumber.class] &&
                    [clocks[@"displayCareTime"] isKindOfClass:NSNumber.class];
                double epoch = [clocks[@"sessionEpoch"] doubleValue];
                double animation = [clocks[@"animationTime"] doubleValue];
                double care = [clocks[@"displayCareTime"] doubleValue];
                hasClocks = hasClocks && isfinite(epoch) && epoch > 0 && isfinite(animation) && isfinite(care);
                clocksAvailable = clocksAvailable && hasClocks;
                if (hasClocks) {
                    epochMinimum = MIN(epochMinimum, epoch); epochMaximum = MAX(epochMaximum, epoch);
                    animationMinimum = MIN(animationMinimum, animation); animationMaximum = MAX(animationMaximum, animation);
                    careMinimum = MIN(careMinimum, care); careMaximum = MAX(careMaximum, care);
                }
                item[@"device"] = canvas.device.name ?: NSNull.null;
                item[@"metalTimerPausedAfterStop"] = @(canvas.isPaused);
                [displayReports addObject:item];
                printf("Display %u (%s): requested %ldfps; presented %.2ffps; %.0f×%.0f; backing %s\n",
                    [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue], screen.localizedName.UTF8String,
                    (long)canvas.preferredFramesPerSecond, [item[@"actualPresentedFPS"] doubleValue],
                    canvas.drawableSize.width, canvas.drawableSize.height, backingMatches ? "matches" : "MISMATCH");
            }
            // Preserve the original single-display report fields for callers
            // using the existing CLI. Multi-display FPS is always per display.
            NSMutableDictionary *report = allDisplays ? [NSMutableDictionary dictionary] : [displayReports.firstObject mutableCopy];
            report[@"bundlePath"] = bundle.bundlePath;
            report[@"bundleVersion"] = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: NSNull.null;
            report[@"bundleBuild"] = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: NSNull.null;
            report[@"allDisplays"] = @(allDisplays);
            report[@"displayCount"] = @(displayReports.count);
            report[@"displays"] = displayReports;
            report[@"allDisplayMeasurementsValid"] = @(everyDisplayValid);
            BOOL sameEpoch = clocksAvailable && epochMaximum - epochMinimum < .000001;
            BOOL synchronized = sameEpoch && animationMaximum - animationMinimum <= .1 && careMaximum - careMinimum <= .1;
            report[@"synchronizationChecksAvailable"] = @(clocksAvailable);
            report[@"multipleDisplaysObserved"] = @(contexts.count > 1);
            report[@"sharedSessionEpochMatches"] = clocksAvailable ? @(sameEpoch) : NSNull.null;
            report[@"maximumAnimationSkewSeconds"] = clocksAvailable ? @(animationMaximum - animationMinimum) : NSNull.null;
            report[@"maximumDisplayCareSkewSeconds"] = clocksAvailable ? @(careMaximum - careMinimum) : NSNull.null;
            report[@"allDisplaySynchronizationValid"] = clocksAvailable ? @(synchronized) : NSNull.null;
            report[@"hostingMode"] = @"Actual saver instances in one diagnostic process; cross-process session coordination requires separate verification.";
            report[@"synchronizationMethod"] = @"Renderer clocks captured sequentially immediately before any saver stops; tolerance 0.1 seconds. Per-drawable timestamps measure presentation separately.";
            report[@"measurementSeconds"] = @(measurementSeconds);
            report[@"commonMeasurementStartHostTime"] = @(measurementStart);
            report[@"commonMeasurementEndHostTime"] = @(measurementEnd);
            report[@"warmupSeconds"] = @2;
            report[@"timestamp"] = [[[NSISO8601DateFormatter alloc] init] stringFromDate:NSDate.date];
            if (!writeReport(report, outputPath, &error)) {
                fprintf(stderr, "Could not write report: %s\n", error.localizedDescription.UTF8String);
                return 1;
            }
            printf("Measured %lu display(s) over one %.1fs interval; report: %s\n", (unsigned long)displayReports.count, measurementSeconds, outputPath.UTF8String);
            result = everyDisplayValid && (!allDisplays || synchronized) ? 0 : 1;
            if (result != 0) fprintf(stderr, "A display has insufficient presentations, sample overflow, incorrect backing dimensions, or unavailable/mismatched shared clocks; inspect per-display results.\n");
        } @catch (NSException *exception) {
            fprintf(stderr, "Presentation measurement failed: %s\n", exception.description.UTF8String);
            result = 1;
        } @finally {
            [hostHeartbeat invalidate];
            for (DisplayProbeContext *context in contexts) {
                [context.saver stopAnimation];
                context.canvas.delegate = context.probe.original;
                [context.window orderOut:nil];
                [context.window close];
            }
        }
        return result;
    }
}
